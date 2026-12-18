#include "flutter_window.h"

#include <dwmapi.h>
#include <roapi.h>
#include <sddl.h>
#include <shellapi.h>
#include <shlobj.h>
#include <windows.applicationmodel.h>
#include <winstring.h>
#include <wrl/client.h>

#include <mutex>
#include <optional>
#include <sstream>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"
#include "utils.h"

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif
#ifndef DWMWA_CAPTION_COLOR
#define DWMWA_CAPTION_COLOR 35
#endif
#ifndef DWMWA_TEXT_COLOR
#define DWMWA_TEXT_COLOR 36
#endif

namespace {

constexpr UINT kWmTrayIcon = WM_APP + 100;
constexpr UINT kWmIpcPayload = WM_APP + 101;
constexpr UINT kWmToastAction = WM_APP + 102;
constexpr UINT kWmStoreCallback = WM_APP + 103;
constexpr UINT kWmStartupTaskCallback = WM_APP + 104;
constexpr UINT kTrayIconId = 1;
constexpr UINT kTrimTimerId = 101;

constexpr UINT_PTR kTrimWorkingSetTimerId = 2001;
constexpr UINT kTrimWorkingSetDelayMs = 5000;

constexpr UINT kMenuIdOpen = 1001;
constexpr UINT kMenuIdPauseReceiving = 1002;
constexpr UINT kMenuIdAutoAccept = 1003;
constexpr UINT kMenuIdSendFiles = 1004;
constexpr UINT kMenuIdSettings = 1005;
constexpr UINT kMenuIdQuit = 1006;
constexpr UINT kMenuIdUpdateAvailable = 1007;

constexpr const wchar_t kRunRegistrySubkey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t kRunRegistryValueName[] = L"Closr";

constexpr const wchar_t kFileShellRegistrySubkey[] =
    L"Software\\Classes\\*\\shell\\Closr";
constexpr const wchar_t kFileCommandRegistrySubkey[] =
    L"Software\\Classes\\*\\shell\\Closr\\command";
constexpr const wchar_t kDirShellRegistrySubkey[] =
    L"Software\\Classes\\Directory\\shell\\Closr";
constexpr const wchar_t kDirCommandRegistrySubkey[] =
    L"Software\\Classes\\Directory\\shell\\Closr\\command";

bool WriteRegSzValue(HKEY key, const wchar_t* name, const std::wstring& value) {
  DWORD byte_len = static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
  return ::RegSetValueExW(key, name, 0, REG_SZ,
                          reinterpret_cast<const BYTE*>(value.c_str()),
                          byte_len) == ERROR_SUCCESS;
}

bool WriteShellVerbRegistry(const wchar_t* shell_subkey,
                            const wchar_t* cmd_subkey,
                            const std::wstring& exe_path) {
  HKEY shell_key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, shell_subkey, 0, nullptr,
                        REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &shell_key,
                        nullptr) != ERROR_SUCCESS) {
    return false;
  }
  std::wstring icon_val = L"\"" + exe_path + L"\",0";
  bool ok = WriteRegSzValue(shell_key, nullptr, L"Send with Closr") &&
            WriteRegSzValue(shell_key, L"Icon", icon_val) &&
            WriteRegSzValue(shell_key, L"MultiSelectModel", L"Player");
  ::RegCloseKey(shell_key);
  if (!ok) {
    return false;
  }

  HKEY cmd_key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, cmd_subkey, 0, nullptr,
                        REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &cmd_key,
                        nullptr) != ERROR_SUCCESS) {
    return false;
  }
  std::wstring cmd_val = L"\"" + exe_path + L"\" \"%1\"";
  ok = WriteRegSzValue(cmd_key, nullptr, cmd_val);
  ::RegCloseKey(cmd_key);
  return ok;
}

bool HasNonEmptyDefaultRegSz(const wchar_t* subkey) {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, subkey, 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  wchar_t buffer[1024];
  DWORD size = sizeof(buffer);
  DWORD type = 0;
  LONG res = ::RegQueryValueExW(
      key, nullptr, nullptr, &type,
      reinterpret_cast<LPBYTE>(buffer), &size);
  ::RegCloseKey(key);
  return res == ERROR_SUCCESS && (type == REG_SZ || type == REG_EXPAND_SZ) &&
         size > sizeof(wchar_t);
}

void UpdateSendToShortcut(bool enabled, const std::wstring& exe_path) {
  wchar_t sendto_dir[MAX_PATH];
  if (FAILED(::SHGetFolderPathW(nullptr, CSIDL_SENDTO, nullptr,
                                SHGFP_TYPE_CURRENT, sendto_dir))) {
    return;
  }
  std::wstring legacy_lnk = std::wstring(sendto_dir) + L"\\Beside.lnk";
  ::DeleteFileW(legacy_lnk.c_str());
  std::wstring lnk_path = std::wstring(sendto_dir) + L"\\Closr.lnk";
  if (!enabled) {
    ::DeleteFileW(lnk_path.c_str());
    return;
  }

  Microsoft::WRL::ComPtr<IShellLinkW> shell_link;
  if (FAILED(::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&shell_link)))) {
    return;
  }
  shell_link->SetPath(exe_path.c_str());
  std::wstring work_dir = exe_path;
  size_t slash = work_dir.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    work_dir.resize(slash);
    shell_link->SetWorkingDirectory(work_dir.c_str());
  }
  shell_link->SetIconLocation(exe_path.c_str(), 0);
  shell_link->SetDescription(L"Send files and folders with Closr");

  Microsoft::WRL::ComPtr<IPersistFile> persist_file;
  if (SUCCEEDED(shell_link.As(&persist_file))) {
    persist_file->Save(lnk_path.c_str(), TRUE);
  }
}

std::string GetStringArg(const flutter::EncodableMap* args, const char* key,
                         const std::string& fallback = "") {
  if (!args) {
    return fallback;
  }
  auto it = args->find(flutter::EncodableValue(key));
  if (it != args->end()) {
    if (const auto* val = std::get_if<std::string>(&it->second)) {
      return *val;
    }
  }
  return fallback;
}

bool GetBoolArg(const flutter::EncodableMap* args, const char* key,
                bool fallback = false) {
  if (!args) {
    return fallback;
  }
  auto it = args->find(flutter::EncodableValue(key));
  if (it != args->end()) {
    if (const auto* val = std::get_if<bool>(&it->second)) {
      return *val;
    }
  }
  return fallback;
}

int GetIntArg(const flutter::EncodableMap* args, const char* key,
              int fallback = 0) {
  if (!args) {
    return fallback;
  }
  auto it = args->find(flutter::EncodableValue(key));
  if (it != args->end()) {
    if (const auto* val = std::get_if<int32_t>(&it->second)) {
      return *val;
    }
    if (const auto* val64 = std::get_if<int64_t>(&it->second)) {
      return static_cast<int>(*val64);
    }
  }
  return fallback;
}

constexpr const wchar_t kBesideStartupTaskId[] = L"ClosrStartupTask";

struct StartupTaskPendingResult {
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> method_result;
  bool value = false;
};

struct StartupTaskCallbackState {
  std::mutex mutex;
  HWND hwnd = nullptr;
  bool shutdown = false;
  std::vector<StartupTaskPendingResult> pending;
};

std::shared_ptr<StartupTaskCallbackState> g_startup_task_state;

void InitStartupTaskQueue(HWND hwnd) {
  auto state = std::make_shared<StartupTaskCallbackState>();
  state->hwnd = hwnd;
  state->shutdown = false;
  g_startup_task_state = state;
}

void ShutdownStartupTaskQueue() {
  if (g_startup_task_state) {
    std::lock_guard<std::mutex> lock(g_startup_task_state->mutex);
    g_startup_task_state->shutdown = true;
    g_startup_task_state->hwnd = nullptr;
    g_startup_task_state->pending.clear();
  }
}

void DrainStartupTaskQueue() {
  if (!g_startup_task_state) {
    return;
  }
  std::vector<StartupTaskPendingResult> ready;
  {
    std::lock_guard<std::mutex> lock(g_startup_task_state->mutex);
    if (g_startup_task_state->shutdown) {
      return;
    }
    ready.swap(g_startup_task_state->pending);
  }
  for (auto& item : ready) {
    if (item.method_result) {
      item.method_result->Success(flutter::EncodableValue(item.value));
    }
  }
}

void EnqueueStartupTaskResult(
    const std::shared_ptr<StartupTaskCallbackState>& state,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
    bool value) {
  if (!state || !result) {
    return;
  }
  HWND hwnd_to_notify = nullptr;
  {
    std::lock_guard<std::mutex> lock(state->mutex);
    if (state->shutdown || state->hwnd == nullptr) {
      return;
    }
    hwnd_to_notify = state->hwnd;
    StartupTaskPendingResult item;
    item.method_result = std::move(result);
    item.value = value;
    state->pending.push_back(std::move(item));
  }
  if (hwnd_to_notify != nullptr) {
    ::PostMessageW(hwnd_to_notify, kWmStartupTaskCallback, 0, 0);
  }
}

using StartupTaskGetOp =
    __FIAsyncOperation_1_Windows__CApplicationModel__CStartupTask;
using StartupTaskGetHandler =
    __FIAsyncOperationCompletedHandler_1_Windows__CApplicationModel__CStartupTask;
using StartupTaskEnableOp =
    __FIAsyncOperation_1_Windows__CApplicationModel__CStartupTaskState;
using StartupTaskEnableHandler =
    __FIAsyncOperationCompletedHandler_1_Windows__CApplicationModel__CStartupTaskState;

bool IsStartupStateEnabled(ABI::Windows::ApplicationModel::StartupTaskState st) {
  return st == ABI::Windows::ApplicationModel::StartupTaskState_Enabled ||
         st == ABI::Windows::ApplicationModel::StartupTaskState_EnabledByPolicy;
}

class StartupTaskEnableCompletedCallback final
    : public StartupTaskEnableHandler {
 public:
  StartupTaskEnableCompletedCallback(
      std::shared_ptr<StartupTaskCallbackState> state,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
      Microsoft::WRL::ComPtr<StartupTaskEnableOp> op)
      : ref_count_(1),
        state_(std::move(state)),
        method_result_(std::move(result)),
        op_(std::move(op)) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppvObject) override {
    if (!ppvObject) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IAgileObject) ||
        IsEqualIID(riid, __uuidof(StartupTaskEnableHandler))) {
      *ppvObject = static_cast<StartupTaskEnableHandler*>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return ::InterlockedIncrement(&ref_count_);
  }

  ULONG STDMETHODCALLTYPE Release() override {
    ULONG count = ::InterlockedDecrement(&ref_count_);
    if (count == 0) {
      delete this;
    }
    return count;
  }

  HRESULT STDMETHODCALLTYPE Invoke(
      StartupTaskEnableOp* async_info,
      ABI::Windows::Foundation::AsyncStatus status) override {
    bool enabled = false;
    if (status == ABI::Windows::Foundation::AsyncStatus::Completed &&
        async_info) {
      ABI::Windows::ApplicationModel::StartupTaskState task_state =
          ABI::Windows::ApplicationModel::StartupTaskState_Disabled;
      if (SUCCEEDED(async_info->GetResults(&task_state))) {
        enabled = IsStartupStateEnabled(task_state);
      }
    }
    op_.Reset();
    EnqueueStartupTaskResult(state_, std::move(method_result_), enabled);
    return S_OK;
  }

 private:
  ~StartupTaskEnableCompletedCallback() = default;
  volatile LONG ref_count_;
  std::shared_ptr<StartupTaskCallbackState> state_;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
      method_result_;
  Microsoft::WRL::ComPtr<StartupTaskEnableOp> op_;
};

class StartupTaskGetCompletedCallback final : public StartupTaskGetHandler {
 public:
  enum class Action { kQuery, kEnable, kDisable };

  StartupTaskGetCompletedCallback(
      std::shared_ptr<StartupTaskCallbackState> state, Action action,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
      Microsoft::WRL::ComPtr<StartupTaskGetOp> op)
      : ref_count_(1),
        state_(std::move(state)),
        action_(action),
        method_result_(std::move(result)),
        op_(std::move(op)) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppvObject) override {
    if (!ppvObject) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IAgileObject) ||
        IsEqualIID(riid, __uuidof(StartupTaskGetHandler))) {
      *ppvObject = static_cast<StartupTaskGetHandler*>(this);
      AddRef();
      return S_OK;
    }
    *ppvObject = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return ::InterlockedIncrement(&ref_count_);
  }

  ULONG STDMETHODCALLTYPE Release() override {
    ULONG count = ::InterlockedDecrement(&ref_count_);
    if (count == 0) {
      delete this;
    }
    return count;
  }

  HRESULT STDMETHODCALLTYPE Invoke(
      StartupTaskGetOp* async_info,
      ABI::Windows::Foundation::AsyncStatus status) override {
    if (status != ABI::Windows::Foundation::AsyncStatus::Completed ||
        !async_info) {
      op_.Reset();
      EnqueueStartupTaskResult(state_, std::move(method_result_), false);
      return S_OK;
    }

    Microsoft::WRL::ComPtr<ABI::Windows::ApplicationModel::IStartupTask> task;
    HRESULT hr = async_info->GetResults(&task);
    op_.Reset();
    if (FAILED(hr) || !task) {
      EnqueueStartupTaskResult(state_, std::move(method_result_), false);
      return S_OK;
    }

    if (action_ == Action::kQuery) {
      ABI::Windows::ApplicationModel::StartupTaskState st =
          ABI::Windows::ApplicationModel::StartupTaskState_Disabled;
      bool enabled = SUCCEEDED(task->get_State(&st)) && IsStartupStateEnabled(st);
      EnqueueStartupTaskResult(state_, std::move(method_result_), enabled);
      return S_OK;
    }

    if (action_ == Action::kDisable) {
      HRESULT dis_hr = task->Disable();
      EnqueueStartupTaskResult(state_, std::move(method_result_),
                               SUCCEEDED(dis_hr));
      return S_OK;
    }

    // Action::kEnable
    Microsoft::WRL::ComPtr<StartupTaskEnableOp> enable_op;
    HRESULT req_hr = task->RequestEnableAsync(&enable_op);
    if (FAILED(req_hr) || !enable_op) {
      EnqueueStartupTaskResult(state_, std::move(method_result_), false);
      return S_OK;
    }

    Microsoft::WRL::ComPtr<StartupTaskEnableHandler> enable_handler;
    enable_handler.Attach(new StartupTaskEnableCompletedCallback(
        state_, std::move(method_result_), enable_op));
    enable_op->put_Completed(enable_handler.Get());
    return S_OK;
  }

 private:
  ~StartupTaskGetCompletedCallback() = default;
  volatile LONG ref_count_;
  std::shared_ptr<StartupTaskCallbackState> state_;
  Action action_;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
      method_result_;
  Microsoft::WRL::ComPtr<StartupTaskGetOp> op_;
};

void StartPackagedStartupTaskOp(
    StartupTaskGetCompletedCallback::Action action,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (!g_startup_task_state) {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  HSTRING_HEADER class_header{};
  HSTRING class_name = nullptr;
  const UINT32 class_len = static_cast<UINT32>(
      wcslen(RuntimeClass_Windows_ApplicationModel_StartupTask));
  HRESULT hr = ::WindowsCreateStringReference(
      RuntimeClass_Windows_ApplicationModel_StartupTask, class_len,
      &class_header, &class_name);
  if (FAILED(hr)) {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  Microsoft::WRL::ComPtr<ABI::Windows::ApplicationModel::IStartupTaskStatics>
      statics;
  hr = ::RoGetActivationFactory(class_name, IID_PPV_ARGS(&statics));
  if (FAILED(hr) || !statics) {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  HSTRING_HEADER id_header{};
  HSTRING id_hstr = nullptr;
  const UINT32 id_len = static_cast<UINT32>(wcslen(kBesideStartupTaskId));
  hr = ::WindowsCreateStringReference(kBesideStartupTaskId, id_len, &id_header,
                                      &id_hstr);
  if (FAILED(hr)) {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  Microsoft::WRL::ComPtr<StartupTaskGetOp> op;
  hr = statics->GetAsync(id_hstr, &op);
  if (FAILED(hr) || !op) {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  Microsoft::WRL::ComPtr<StartupTaskGetHandler> handler;
  handler.Attach(new StartupTaskGetCompletedCallback(
      g_startup_task_state, action, std::move(result), op));
  op->put_Completed(handler.Get());
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project,
                             bool start_minimized,
                             std::vector<std::string> initial_args)
    : project_(project),
      start_minimized_(start_minimized),
      initial_args_(std::move(initial_args)) {}

FlutterWindow::~FlutterWindow() {
  CancelTrimWorkingSetTimer();
  ShutdownStartupTaskQueue();
  store_license_manager_.Shutdown();
  toast_manager_.Shutdown();
  StopIpcServer();
  RemoveTrayIcon();
}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  wm_taskbar_created_ = ::RegisterWindowMessageW(L"TaskbarCreated");

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  // Initialize system tray icon, native toast manager, and single-instance IPC
  // server. Packaged Store-only channels (StartupTask & StoreLicenseManager)
  // are initialized only inside an MSIX package context.
  InitTrayIcon();
  toast_manager_.Initialize(GetHandle(), kWmToastAction);
  if (IsPackaged()) {
    InitStartupTaskQueue(GetHandle());
    store_license_manager_.Initialize(GetHandle(), kWmStoreCallback,
                                      flutter_controller_->engine()->messenger());
  }
  StartIpcServer();

  // Register window, tray, and toast channel for Flutter <-> Windows communication.
  window_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "com.beside.app/window",
          &flutter::StandardMethodCodec::GetInstance());

  window_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        const std::string& method = call.method_name();
        const auto* arguments =
            std::get_if<flutter::EncodableMap>(call.arguments());

        if (method == "setWindowTheme") {
          bool is_dark = GetBoolArg(arguments, "isDark", true);
          HWND hwnd = GetHandle();
          if (hwnd) {
            BOOL enable_dark_mode = is_dark ? TRUE : FALSE;
            DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE,
                                  &enable_dark_mode, sizeof(enable_dark_mode));
            COLORREF caption_color =
                is_dark ? RGB(12, 13, 16) : RGB(248, 249, 250);
            DwmSetWindowAttribute(hwnd, DWMWA_CAPTION_COLOR, &caption_color,
                                  sizeof(caption_color));
            COLORREF text_color =
                is_dark ? RGB(255, 255, 255) : RGB(26, 29, 32);
            DwmSetWindowAttribute(hwnd, DWMWA_TEXT_COLOR, &text_color,
                                  sizeof(text_color));
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "showWindow") {
          ShowAndActivateWindow();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "hideWindow") {
          HideToTray();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "trimWorkingSet") {
          TrimWorkingSet();
          result->Success(flutter::EncodableValue(true));
        } else if (method == "isWindowVisible") {
          HWND hwnd = GetHandle();
          bool visible = hwnd != nullptr && ::IsWindowVisible(hwnd) == TRUE &&
                         ::IsIconic(hwnd) == FALSE;
          result->Success(flutter::EncodableValue(visible));
        } else if (method == "quitApplication") {
          is_quitting_ = true;
          toast_manager_.Shutdown();
          RemoveTrayIcon();
          HWND hwnd = GetHandle();
          if (hwnd) {
            ::DestroyWindow(hwnd);
          } else {
            ::PostQuitMessage(0);
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "updateTrayState") {
          if (arguments) {
            auto paused_it = arguments->find(flutter::EncodableValue("receivingPaused"));
            if (paused_it != arguments->end()) {
              if (const auto* val = std::get_if<bool>(&paused_it->second)) {
                tray_receiving_paused_ = *val;
              }
            }
            auto auto_it = arguments->find(flutter::EncodableValue("autoAccept"));
            if (auto_it != arguments->end()) {
              if (const auto* val = std::get_if<bool>(&auto_it->second)) {
                tray_auto_accept_ = *val;
              }
            }
            auto tip_it = arguments->find(flutter::EncodableValue("tooltip"));
            if (tip_it != arguments->end()) {
              if (const auto* val = std::get_if<std::string>(&tip_it->second)) {
                UpdateTrayTooltip(Utf16FromUtf8(*val));
              }
            }
            auto upd_it = arguments->find(
                flutter::EncodableValue("updateAvailableVersion"));
            if (upd_it != arguments->end()) {
              if (const auto* val = std::get_if<std::string>(&upd_it->second)) {
                tray_update_version_ = Utf16FromUtf8(*val);
              } else {
                tray_update_version_.clear();
              }
            }
          }
          result->Success(flutter::EncodableValue(true));
        } else if (method == "showTrayBalloon") {
          std::wstring title = Utf16FromUtf8(
              GetStringArg(arguments, "title", "Closr is still running"));
          std::wstring body = Utf16FromUtf8(GetStringArg(
              arguments, "body",
              "Closr stays in the system tray so you can receive files anytime."));
          ShowTrayBalloon(title, body);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "showIncomingTransferToast") {
          std::string transfer_id = GetStringArg(arguments, "transferId");
          std::wstring title =
              Utf16FromUtf8(GetStringArg(arguments, "title", "Incoming transfer"));
          std::wstring body = Utf16FromUtf8(GetStringArg(arguments, "body"));
          std::wstring attribution =
              Utf16FromUtf8(GetStringArg(arguments, "attribution"));
          bool ok = toast_manager_.ShowIncomingTransferToast(
              transfer_id, title, body, attribution);
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "showPendingSummaryToast") {
          int pending_count = GetIntArg(arguments, "pendingCount", 2);
          bool ok = toast_manager_.ShowPendingSummaryToast(pending_count);
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "showCompletionToast") {
          std::string transfer_id = GetStringArg(arguments, "transferId");
          std::wstring title =
              Utf16FromUtf8(GetStringArg(arguments, "title", "Transfer complete"));
          std::wstring body = Utf16FromUtf8(GetStringArg(arguments, "body"));
          bool is_text = GetBoolArg(arguments, "isText", false);
          bool is_dir = GetBoolArg(arguments, "isDirectory", false);
          std::string saved_path = GetStringArg(arguments, "savedPath");
          bool ok = toast_manager_.ShowCompletionToast(
              transfer_id, title, body, is_text, is_dir, saved_path);
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "showFailureToast") {
          std::string transfer_id = GetStringArg(arguments, "transferId");
          std::wstring title =
              Utf16FromUtf8(GetStringArg(arguments, "title", "Transfer failed"));
          std::wstring body = Utf16FromUtf8(GetStringArg(arguments, "body"));
          bool ok =
              toast_manager_.ShowFailureToast(transfer_id, title, body);
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "dismissToast") {
          std::string tag = GetStringArg(arguments, "tag");
          toast_manager_.DismissToast(tag);
          result->Success(flutter::EncodableValue(true));
        } else if (method == "getStartWithWindows") {
          if (IsPackaged()) {
            StartPackagedStartupTaskOp(
                StartupTaskGetCompletedCallback::Action::kQuery,
                std::move(result));
          } else {
            result->Success(flutter::EncodableValue(GetStartWithWindows()));
          }
        } else if (method == "setStartWithWindows") {
          bool enabled = GetBoolArg(arguments, "enabled", false);
          if (IsPackaged()) {
            StartPackagedStartupTaskOp(
                enabled ? StartupTaskGetCompletedCallback::Action::kEnable
                        : StartupTaskGetCompletedCallback::Action::kDisable,
                std::move(result));
          } else {
            bool ok = SetStartWithWindows(enabled);
            result->Success(flutter::EncodableValue(ok));
          }
        } else if (method == "getExplorerContextMenu") {
          result->Success(
              flutter::EncodableValue(GetExplorerContextMenuEnabled()));
        } else if (method == "setExplorerContextMenu") {
          bool enabled = GetBoolArg(arguments, "enabled", true);
          bool ok = SetExplorerContextMenuEnabled(enabled);
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "getInitialCommandLineArgs") {
          dart_ready_for_ipc_ = true;
          flutter::EncodableList list;
          for (const auto& arg : initial_args_) {
            if (arg != "--minimized" && arg != "--show" &&
                arg != "--toast-activated" && arg != "-Embedding") {
              list.push_back(flutter::EncodableValue(arg));
            }
          }
          initial_args_.clear();
          result->Success(flutter::EncodableValue(list));
          if (IsPackaged()) {
            HandlePendingToastActivations();
          }
        } else if (method == "openUrl") {
          std::string url = GetStringArg(arguments, "url");
          bool ok = false;
          // Enforce strict https:// prefix (plus ms-windows-store:// when
          // running as a packaged Store app) and disallow control/whitespace.
          bool allowed_scheme =
              url.size() > 8 && _strnicmp(url.c_str(), "https://", 8) == 0;
          if (!allowed_scheme && IsPackaged()) {
            allowed_scheme =
                url.size() > 19 &&
                _strnicmp(url.c_str(), "ms-windows-store://", 19) == 0;
          }
          if (allowed_scheme) {
            bool has_unsafe_char = false;
            for (unsigned char ch : url) {
              if (ch <= 0x20 || ch == '"' || ch == '<' || ch == '>') {
                has_unsafe_char = true;
                break;
              }
            }
            if (!has_unsafe_char) {
              std::wstring wide_url = Utf16FromUtf8(url);
              HINSTANCE inst = ::ShellExecuteW(
                  nullptr, L"open", wide_url.c_str(), nullptr, nullptr,
                  SW_SHOWNORMAL);
              ok = reinterpret_cast<INT_PTR>(inst) > 32;
            }
          }
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "revealFileInFolder") {
          std::string file_path = GetStringArg(arguments, "path");
          bool ok = false;
          if (!file_path.empty()) {
            std::wstring wide_path = Utf16FromUtf8(file_path);
            DWORD attrs = ::GetFileAttributesW(wide_path.c_str());
            if (attrs != INVALID_FILE_ATTRIBUTES) {
              PIDLIST_ABSOLUTE pidl = ::ILCreateFromPathW(wide_path.c_str());
              if (pidl != nullptr) {
                HRESULT hr =
                    ::SHOpenFolderAndSelectItems(pidl, 0, nullptr, 0);
                ::ILFree(pidl);
                ok = SUCCEEDED(hr);
              }
            }
          }
          result->Success(flutter::EncodableValue(ok));
        } else if (method == "isPackaged") {
          result->Success(flutter::EncodableValue(IsPackaged()));
        } else if (method == "getPackagedLocalDataDir") {
          if (!IsPackaged()) {
            result->Success(flutter::EncodableValue());
          } else {
            std::wstring local_state = GetPackagedLocalStatePath();
            if (local_state.empty()) {
              result->Success(flutter::EncodableValue());
            } else {
              result->Success(flutter::EncodableValue(
                  Utf8FromUtf16(local_state.c_str())));
            }
          }
        } else {
          result->NotImplemented();
        }
      });

  if (!start_minimized_) {
    flutter_controller_->engine()->SetNextFrameCallback([&]() {
      if (!start_minimized_) {
        this->Show();
      }
    });
  }

  // Ensure a frame is pending so the Dart isolate initializes even when hidden.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  ShutdownStartupTaskQueue();
  store_license_manager_.Shutdown();
  toast_manager_.Shutdown();
  StopIpcServer();
  RemoveTrayIcon();
  window_channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::ShowAndActivateWindow() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }
CancelTrimWorkingSetTimer();
  int64_t click_time = static_cast<int64_t>(::GetTickCount64());
  start_minimized_ = false;
  if (::IsIconic(hwnd)) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  ::SetForegroundWindow(hwnd);
  ::BringWindowToTop(hwnd);
  if (flutter_controller_) {
    flutter_controller_->ForceRedraw();
  }
  InvokeDartTrayAction("windowShown", click_time);
}

void FlutterWindow::HideToTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }
  ::ShowWindow(hwnd, SW_HIDE);
ScheduleTrimWorkingSetTimer();
  InvokeDartTrayAction("windowHiddenToTray");
}

void FlutterWindow::ScheduleTrimWorkingSetTimer() {
  HWND hwnd = GetHandle();
  if (hwnd) {
    CancelTrimWorkingSetTimer();
    ::SetTimer(hwnd, kTrimWorkingSetTimerId, kTrimWorkingSetDelayMs, nullptr);
    trim_timer_active_ = true;
  }
}

void FlutterWindow::CancelTrimWorkingSetTimer() {
  HWND hwnd = GetHandle();
  if (hwnd && trim_timer_active_) {
    ::KillTimer(hwnd, kTrimWorkingSetTimerId);
    trim_timer_active_ = false;
  }
}

void FlutterWindow::TrimWorkingSet() {
  HWND hwnd = GetHandle();
CancelTrimWorkingSetTimer();
  if (hwnd && (!::IsWindowVisible(hwnd) || ::IsIconic(hwnd))) {
    ::SetProcessWorkingSetSize(::GetCurrentProcess(), static_cast<SIZE_T>(-1), static_cast<SIZE_T>(-1));
  }
}

void FlutterWindow::InitTrayIcon() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }
  ZeroMemory(&nid_, sizeof(nid_));
  nid_.cbSize = sizeof(NOTIFYICONDATAW);
  nid_.hWnd = hwnd;
  nid_.uID = kTrayIconId;
  nid_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid_.uCallbackMessage = kWmTrayIcon;
  nid_.hIcon = ::LoadIconW(::GetModuleHandleW(nullptr),
                           MAKEINTRESOURCEW(IDI_APP_ICON));
  wcsncpy_s(nid_.szTip, tray_tooltip_.c_str(), _TRUNCATE);

  if (::Shell_NotifyIconW(NIM_ADD, &nid_)) {
    tray_initialized_ = true;
  }
}

void FlutterWindow::RemoveTrayIcon() {
  if (tray_initialized_) {
    ::Shell_NotifyIconW(NIM_DELETE, &nid_);
    tray_initialized_ = false;
  }
}

void FlutterWindow::UpdateTrayTooltip(const std::wstring& tooltip) {
  tray_tooltip_ = tooltip;
  if (!tray_initialized_) {
    return;
  }
  nid_.uFlags = NIF_TIP;
  wcsncpy_s(nid_.szTip, tray_tooltip_.c_str(), _TRUNCATE);
  ::Shell_NotifyIconW(NIM_MODIFY, &nid_);
}

void FlutterWindow::ShowTrayBalloon(const std::wstring& title,
                                    const std::wstring& body) {
  if (!tray_initialized_) {
    return;
  }
  nid_.uFlags = NIF_INFO;
  nid_.dwInfoFlags = NIIF_INFO;
  wcsncpy_s(nid_.szInfoTitle, title.c_str(), _TRUNCATE);
  wcsncpy_s(nid_.szInfo, body.c_str(), _TRUNCATE);
  ::Shell_NotifyIconW(NIM_MODIFY, &nid_);
  // Restore standard flags so subsequent updates don't re-trigger the balloon.
  nid_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
}

void FlutterWindow::ShowTrayContextMenu() {
  HWND hwnd = GetHandle();
  if (!hwnd) {
    return;
  }

  HMENU menu = ::CreatePopupMenu();
  if (!menu) {
    return;
  }

  ::AppendMenuW(menu, MF_STRING, kMenuIdOpen, L"Open");
  ::SetMenuDefaultItem(menu, kMenuIdOpen, FALSE);
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);

  UINT pause_flags = MF_STRING | (tray_receiving_paused_ ? MF_CHECKED : MF_UNCHECKED);
  ::AppendMenuW(menu, pause_flags, kMenuIdPauseReceiving, L"Pause receiving");

  UINT auto_flags = MF_STRING | (tray_auto_accept_ ? MF_CHECKED : MF_UNCHECKED);
  ::AppendMenuW(menu, auto_flags, kMenuIdAutoAccept, L"Auto-accept");

  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kMenuIdSendFiles, L"Send files...");
  ::AppendMenuW(menu, MF_STRING, kMenuIdSettings, L"Settings");
  if (!tray_update_version_.empty()) {
    std::wstring update_label =
        L"Update available (v" + tray_update_version_ + L")...";
    ::AppendMenuW(menu, MF_STRING, kMenuIdUpdateAvailable,
                  update_label.c_str());
  }
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kMenuIdQuit, L"Quit");

  POINT pt;
  ::GetCursorPos(&pt);

  // SetForegroundWindow is required by Win32 so the popup menu dismisses when
  // clicking outside.
  ::SetForegroundWindow(hwnd);
  UINT cmd = ::TrackPopupMenu(
      menu,
      TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN,
      pt.x, pt.y, 0, hwnd, nullptr);
  ::PostMessageW(hwnd, WM_NULL, 0, 0);
  ::DestroyMenu(menu);

  switch (cmd) {
    case kMenuIdOpen:
      ShowAndActivateWindow();
      InvokeDartTrayAction("open");
      break;
    case kMenuIdPauseReceiving:
      InvokeDartTrayAction("togglePauseReceiving");
      break;
    case kMenuIdAutoAccept:
      InvokeDartTrayAction("toggleAutoAccept");
      break;
    case kMenuIdSendFiles:
      ShowAndActivateWindow();
      InvokeDartTrayAction("sendFiles");
      break;
    case kMenuIdSettings:
      ShowAndActivateWindow();
      InvokeDartTrayAction("openSettings");
      break;
    case kMenuIdUpdateAvailable:
      ShowAndActivateWindow();
      InvokeDartTrayAction("updateAvailable");
      break;
    case kMenuIdQuit:
      InvokeDartTrayAction("quit");
      break;
    default:
      break;
  }
}

void FlutterWindow::InvokeDartTrayAction(const std::string& action,
                                         int64_t timestamp) {
  if (!window_channel_) {
    if (action == "quit") {
      is_quitting_ = true;
      RemoveTrayIcon();
      HWND hwnd = GetHandle();
      if (hwnd) {
        ::DestroyWindow(hwnd);
      } else {
        ::PostQuitMessage(0);
      }
    }
    return;
  }
  flutter::EncodableMap args;
  args[flutter::EncodableValue("action")] = flutter::EncodableValue(action);
  if (timestamp > 0) {
    args[flutter::EncodableValue("timestamp")] = flutter::EncodableValue(timestamp);
  }
  window_channel_->InvokeMethod(
      "onTrayAction",
      std::make_unique<flutter::EncodableValue>(args));
}

void FlutterWindow::StartIpcServer() {
  if (ipc_running_.exchange(true)) {
    return;
  }
  ipc_stop_event_ = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
  ipc_thread_ = std::thread(&FlutterWindow::RunIpcServerLoop, this);
}

void FlutterWindow::StopIpcServer() {
  if (!ipc_running_.exchange(false)) {
    return;
  }
  if (ipc_stop_event_) {
    ::SetEvent(ipc_stop_event_);
  }
  if (ipc_thread_.joinable()) {
    ipc_thread_.join();
  }
  if (ipc_stop_event_) {
    ::CloseHandle(ipc_stop_event_);
    ipc_stop_event_ = nullptr;
  }
}

void FlutterWindow::RunIpcServerLoop() {
  std::wstring pipe_name = GetLocalIpcPipeName();
  std::wstring user_sid = GetCurrentUserSidString();

  // Restrict named pipe access strictly to the current user (SDDL: D:P(A;;GA;;;<SID>)).
  PSECURITY_DESCRIPTOR sd = nullptr;
  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(SECURITY_ATTRIBUTES);
  sa.bInheritHandle = FALSE;

  std::wstring sddl = L"D:P(A;;GA;;;" + user_sid + L")";
  if (::ConvertStringSecurityDescriptorToSecurityDescriptorW(
          sddl.c_str(), SDDL_REVISION_1, &sd, nullptr)) {
    sa.lpSecurityDescriptor = sd;
  }

  bool first_pipe_instance = true;
  while (ipc_running_.load()) {
    DWORD open_mode = PIPE_ACCESS_INBOUND | FILE_FLAG_OVERLAPPED;
    if (first_pipe_instance) {
      open_mode |= FILE_FLAG_FIRST_PIPE_INSTANCE;
    }
    HANDLE pipe = ::CreateNamedPipeW(
        pipe_name.c_str(),
        open_mode,
        PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
        PIPE_UNLIMITED_INSTANCES,
        65536,
        65536,
        0,
        sa.lpSecurityDescriptor ? &sa : nullptr);

    if (pipe == INVALID_HANDLE_VALUE && first_pipe_instance) {
      // Retry without FILE_FLAG_FIRST_PIPE_INSTANCE in case previous instance is closing.
      pipe = ::CreateNamedPipeW(
          pipe_name.c_str(),
          PIPE_ACCESS_INBOUND | FILE_FLAG_OVERLAPPED,
          PIPE_TYPE_BYTE | PIPE_READMODE_BYTE | PIPE_WAIT | PIPE_REJECT_REMOTE_CLIENTS,
          PIPE_UNLIMITED_INSTANCES,
          65536,
          65536,
          0,
          sa.lpSecurityDescriptor ? &sa : nullptr);
    }
    first_pipe_instance = false;

    if (pipe == INVALID_HANDLE_VALUE) {
      if (::WaitForSingleObject(ipc_stop_event_, 200) == WAIT_OBJECT_0) {
        break;
      }
      continue;
    }

    OVERLAPPED ov{};
    ov.hEvent = ::CreateEventW(nullptr, TRUE, FALSE, nullptr);
    if (!ov.hEvent) {
      ::CloseHandle(pipe);
      break;
    }

    BOOL connected = ::ConnectNamedPipe(pipe, &ov);
    DWORD err = ::GetLastError();
    bool client_ready = false;

    if (connected) {
      client_ready = true;
    } else if (err == ERROR_PIPE_CONNECTED) {
      client_ready = true;
    } else if (err == ERROR_IO_PENDING) {
      HANDLE wait_handles[2] = {ipc_stop_event_, ov.hEvent};
      DWORD wait_res = ::WaitForMultipleObjects(2, wait_handles, FALSE, INFINITE);
      if (wait_res == WAIT_OBJECT_0 + 1) {
        DWORD dummy = 0;
        if (::GetOverlappedResult(pipe, &ov, &dummy, FALSE)) {
          client_ready = true;
        }
      } else {
        ::CancelIo(pipe);
      }
    }

    if (client_ready && ipc_running_.load()) {
      std::string raw_payload;
      char buffer[4096];
      for (;;) {
        OVERLAPPED read_ov{};
        read_ov.hEvent = ov.hEvent;
        ::ResetEvent(ov.hEvent);
        DWORD bytes_read = 0;
        BOOL read_ok = ::ReadFile(pipe, buffer, sizeof(buffer), &bytes_read, &read_ov);
        if (!read_ok && ::GetLastError() == ERROR_IO_PENDING) {
          HANDLE wait_handles[2] = {ipc_stop_event_, ov.hEvent};
          DWORD wait_res = ::WaitForMultipleObjects(2, wait_handles, FALSE, 2000);
          if (wait_res == WAIT_OBJECT_0 + 1) {
            read_ok = ::GetOverlappedResult(pipe, &read_ov, &bytes_read, FALSE);
          } else {
            ::CancelIo(pipe);
            break;
          }
        }
        if (bytes_read > 0) {
          raw_payload.append(buffer, bytes_read);
        }
        if (!read_ok || bytes_read == 0) {
          break;
        }
      }

      if (!raw_payload.empty()) {
        std::vector<std::string> lines;
        std::stringstream ss(raw_payload);
        std::string line;
        while (std::getline(ss, line, '\n')) {
          if (!line.empty() && line.back() == '\r') {
            line.pop_back();
          }
          if (!line.empty()) {
            lines.push_back(line);
          }
        }
        if (!lines.empty()) {
          {
            std::lock_guard<std::mutex> lock(ipc_mutex_);
            pending_ipc_batches_.push_back(std::move(lines));
          }
          HWND hwnd = GetHandle();
          if (hwnd) {
            ::PostMessageW(hwnd, kWmIpcPayload, 0, 0);
          }
        }
      }
    }

    ::CloseHandle(ov.hEvent);
    ::DisconnectNamedPipe(pipe);
    ::CloseHandle(pipe);
  }

  if (sd) {
    ::LocalFree(sd);
  }
}

void FlutterWindow::HandlePendingIpcPayloads() {
  std::vector<std::vector<std::string>> batches;
  {
    std::lock_guard<std::mutex> lock(ipc_mutex_);
    batches.swap(pending_ipc_batches_);
  }

  std::vector<std::string> forwarded_args;
  bool should_show = false;

  for (const auto& batch : batches) {
    for (const auto& arg : batch) {
      if (arg == "--show") {
        should_show = true;
      } else if (arg == "--minimized" || arg == "--toast-activated" ||
                 arg == "-Embedding") {
        // Background flags — do not force window open.
      } else {
        should_show = true;
        forwarded_args.push_back(arg);
      }
    }
  }

  if (should_show) {
    ShowAndActivateWindow();
  }

  if (!forwarded_args.empty()) {
    if (!dart_ready_for_ipc_ || !window_channel_) {
      // Buffer paths arriving from secondary processes during cold-start
      // multi-select so getInitialCommandLineArgs() returns all of them.
      for (const auto& arg : forwarded_args) {
        initial_args_.push_back(arg);
      }
    } else {
      flutter::EncodableList list;
      for (const auto& arg : forwarded_args) {
        list.push_back(flutter::EncodableValue(arg));
      }
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("args")] = flutter::EncodableValue(list);
      window_channel_->InvokeMethod(
          "onExternalCommandLineArgs",
          std::make_unique<flutter::EncodableValue>(payload));
    }
  }
}

void FlutterWindow::HandlePendingToastActivations() {
  if (IsPackaged() && (!dart_ready_for_ipc_ || !window_channel_)) {
    return;
  }
  std::vector<std::string> activations = toast_manager_.TakePendingActivations();
  for (const auto& raw : activations) {
    std::string action = "open_app";
    std::string transfer_id;
    std::string path;

    std::string query_part = raw;
    size_t path_pos = raw.find("&path=");
    if (path_pos != std::string::npos) {
      path = raw.substr(path_pos + 6);
      query_part = raw.substr(0, path_pos);
    }

    std::stringstream ss(query_part);
    std::string pair;
    while (std::getline(ss, pair, '&')) {
      size_t eq = pair.find('=');
      if (eq != std::string::npos) {
        std::string key = pair.substr(0, eq);
        std::string val = pair.substr(eq + 1);
        if (key == "action") {
          action = val;
        } else if (key == "transferId") {
          transfer_id = val;
        } else if (key == "path" && path.empty()) {
          path = val;
        }
      }
    }

    // Only bring the main window to the foreground for open_app / view_text.
    // Accept, Decline, Copy, Open file, and Open folder work even while hidden!
    if (action == "open_app" || action == "view_text") {
      ShowAndActivateWindow();
    }

    if (window_channel_) {
      flutter::EncodableMap payload;
      payload[flutter::EncodableValue("action")] =
          flutter::EncodableValue(action);
      payload[flutter::EncodableValue("transferId")] =
          flutter::EncodableValue(transfer_id);
      payload[flutter::EncodableValue("path")] = flutter::EncodableValue(path);
      payload[flutter::EncodableValue("raw")] = flutter::EncodableValue(raw);
      window_channel_->InvokeMethod(
          "onToastAction",
          std::make_unique<flutter::EncodableValue>(payload));
    }
  }
}

bool FlutterWindow::GetStartWithWindows() {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, kRunRegistrySubkey, 0, KEY_READ, &key) !=
      ERROR_SUCCESS) {
    return false;
  }
  wchar_t buffer[1024];
  DWORD size = sizeof(buffer);
  DWORD type = 0;
  LONG res = ::RegQueryValueExW(
      key, kRunRegistryValueName, nullptr, &type,
      reinterpret_cast<LPBYTE>(buffer), &size);
  ::RegCloseKey(key);
  return res == ERROR_SUCCESS && (type == REG_SZ || type == REG_EXPAND_SZ) &&
         size > sizeof(wchar_t);
}

bool FlutterWindow::SetStartWithWindows(bool enabled) {
  HKEY key = nullptr;
  if (::RegCreateKeyExW(
          HKEY_CURRENT_USER, kRunRegistrySubkey, 0, nullptr,
          REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &key, nullptr) !=
      ERROR_SUCCESS) {
    return false;
  }

  // Clean up legacy Run\Beside value on upgrade.
  ::RegDeleteValueW(key, L"Beside");

  bool ok = false;
  if (enabled) {
    wchar_t exe_path[MAX_PATH];
    DWORD len = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
    if (len > 0 && len < MAX_PATH) {
      std::wstring cmd = L"\"";
      cmd.append(exe_path, len);
      cmd.append(L"\" --minimized");
      DWORD byte_len = static_cast<DWORD>((cmd.size() + 1) * sizeof(wchar_t));
      ok = (::RegSetValueExW(
                key, kRunRegistryValueName, 0, REG_SZ,
                reinterpret_cast<const BYTE*>(cmd.c_str()), byte_len) ==
            ERROR_SUCCESS);
    }
  } else {
    LONG res = ::RegDeleteValueW(key, kRunRegistryValueName);
    ok = (res == ERROR_SUCCESS || res == ERROR_FILE_NOT_FOUND);
  }

  ::RegCloseKey(key);
  return ok;
}

bool FlutterWindow::GetExplorerContextMenuEnabled() {
  if (IsPackaged()) {
    return true;
  }
  return HasNonEmptyDefaultRegSz(kFileCommandRegistrySubkey) &&
         HasNonEmptyDefaultRegSz(kDirCommandRegistrySubkey);
}

bool FlutterWindow::SetExplorerContextMenuEnabled(bool enabled) {
  if (IsPackaged()) {
    return true;
  }
  // Clean up legacy Beside Explorer verbs on upgrade.
  ::RegDeleteTreeW(HKEY_CURRENT_USER, L"Software\\Classes\\*\\shell\\Beside");
  ::RegDeleteTreeW(HKEY_CURRENT_USER,
                   L"Software\\Classes\\Directory\\shell\\Beside");
  if (!enabled) {
    LONG r1 = ::RegDeleteTreeW(HKEY_CURRENT_USER, kFileShellRegistrySubkey);
    LONG r2 = ::RegDeleteTreeW(HKEY_CURRENT_USER, kDirShellRegistrySubkey);
    UpdateSendToShortcut(false, L"");
    return (r1 == ERROR_SUCCESS || r1 == ERROR_FILE_NOT_FOUND) &&
           (r2 == ERROR_SUCCESS || r2 == ERROR_FILE_NOT_FOUND);
  }

  wchar_t exe_buf[MAX_PATH];
  DWORD len = ::GetModuleFileNameW(nullptr, exe_buf, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) {
    return false;
  }
  std::wstring exe_path(exe_buf, len);
  bool ok_file = WriteShellVerbRegistry(
      kFileShellRegistrySubkey, kFileCommandRegistrySubkey, exe_path);
  bool ok_dir = WriteShellVerbRegistry(
      kDirShellRegistrySubkey, kDirCommandRegistrySubkey, exe_path);
  UpdateSendToShortcut(true, exe_path);
  return ok_file && ok_dir;
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Enforce strict minimum window sizing via native Windows window manager
  if (message == WM_GETMINMAXINFO) {
    return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
  }
  // Intercept WM_CLOSE before FlutterViewController so closing the window
  // hides it to the system tray instead of terminating the Flutter engine.
  if (message == WM_CLOSE && !is_quitting_) {
    HideToTray();
    return 0;
  }

  if (message == WM_TIMER && wparam == kTrimWorkingSetTimerId) {
    CancelTrimWorkingSetTimer();
    TrimWorkingSet();
    return 0;
  }

  if (message == WM_QUERYENDSESSION || message == WM_ENDSESSION) {
    is_quitting_ = true;
  }

  if (wm_taskbar_created_ != 0 && message == wm_taskbar_created_) {
    tray_initialized_ = false;
    InitTrayIcon();
    return 0;
  }

  if (message == WM_TIMER && wparam == kTrimTimerId) {
    TrimWorkingSet();
    return 0;
  }

  if (message == kWmTrayIcon) {
    UINT mouse_msg = LOWORD(lparam);
    if (mouse_msg == WM_LBUTTONUP || mouse_msg == WM_LBUTTONDBLCLK ||
        mouse_msg == NIN_BALLOONUSERCLICK) {
      int64_t click_time = static_cast<int64_t>(::GetTickCount64());
      ShowAndActivateWindow();
      InvokeDartTrayAction("open", click_time);
      return 0;
    } else if (mouse_msg == WM_RBUTTONUP || mouse_msg == WM_CONTEXTMENU) {
      ShowTrayContextMenu();
      return 0;
    }
  }

  if (message == kWmIpcPayload) {
    HandlePendingIpcPayloads();
    return 0;
  }

  if (message == kWmToastAction) {
    HandlePendingToastActivations();
    return 0;
  }

  if (message == kWmStoreCallback) {
    store_license_manager_.HandleWindowCallback();
    return 0;
  }

  if (message == kWmStartupTaskCallback) {
    DrainStartupTaskQueue();
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
