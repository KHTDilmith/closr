#include "toast_manager.h"

#include <propkey.h>
#include <propvarutil.h>
#include <roapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <windows.data.xml.dom.h>
#include <windows.foundation.h>
#include <winstring.h>

#include "utils.h"

namespace {

constexpr const wchar_t kAppUserModelId[] = L"Com.Tyranox.Closr";

const GUID& ActiveToastActivatorClsid() {
  return IsPackaged() ? kClsidBesideStoreToastActivator
                      : kClsidBesideDirectToastActivator;
}

const wchar_t* ActiveToastActivatorClsidStr() {
  return IsPackaged() ? kClsidBesideStoreToastActivatorStr
                      : kClsidBesideDirectToastActivatorStr;
}

// {53E31837-6600-4A81-9395-75CFFE746F94}
constexpr GUID kIidNotificationActivationCallback = {
    0x53e31837,
    0x6600,
    0x4a81,
    {0x93, 0x95, 0x75, 0xcf, 0xfe, 0x74, 0x6f, 0x94}};

typedef struct NOTIFICATION_USER_INPUT_DATA {
  LPCWSTR Key;
  LPCWSTR Value;
} NOTIFICATION_USER_INPUT_DATA;

MIDL_INTERFACE("53E31837-6600-4A81-9395-75CFFE746F94")
INotificationActivationCallback : public IUnknown {
 public:
  virtual HRESULT STDMETHODCALLTYPE Activate(
      LPCWSTR appUserModelId, LPCWSTR invokedArgs,
      const NOTIFICATION_USER_INPUT_DATA* data, ULONG count) = 0;
};

static ToastManager* g_toast_manager = nullptr;

// Helper RAII wrapper for WinRT HSTRING_HEADER fast-pass strings.
class ScopedHStringRef {
 public:
  explicit ScopedHStringRef(const wchar_t* str) {
    UINT32 len = static_cast<UINT32>(wcslen(str));
    ::WindowsCreateStringReference(str, len, &header_, &hstring_);
  }
  HSTRING get() const { return hstring_; }

 private:
  HSTRING_HEADER header_{};
  HSTRING hstring_ = nullptr;
};

// Lightweight COM implementation of INotificationActivationCallback.
class BesideNotificationActivator final : public INotificationActivationCallback {
 public:
  BesideNotificationActivator() : ref_count_(1) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppvObject) override {
    if (!ppvObject) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) ||
        IsEqualIID(riid, kIidNotificationActivationCallback)) {
      *ppvObject = static_cast<INotificationActivationCallback*>(this);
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

  HRESULT STDMETHODCALLTYPE Activate(
      LPCWSTR /*appUserModelId*/, LPCWSTR invokedArgs,
      const NOTIFICATION_USER_INPUT_DATA* /*data*/, ULONG /*count*/) override {
    if (g_toast_manager) {
      std::wstring args = invokedArgs ? invokedArgs : L"action=open_app";
      if (args.empty()) {
        args = L"action=open_app";
      }
      g_toast_manager->OnToastActivated(args);
    }
    return S_OK;
  }

 private:
  ~BesideNotificationActivator() = default;
  volatile LONG ref_count_;
};

// Lightweight COM class factory for BesideNotificationActivator.
class BesideActivatorClassFactory final : public IClassFactory {
 public:
  BesideActivatorClassFactory() : ref_count_(1) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppvObject) override {
    if (!ppvObject) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IClassFactory)) {
      *ppvObject = static_cast<IClassFactory*>(this);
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

  HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown* pUnkOuter, REFIID riid,
                                           void** ppvObject) override {
    if (pUnkOuter != nullptr) {
      return CLASS_E_NOAGGREGATION;
    }
    BesideNotificationActivator* activator = new BesideNotificationActivator();
    HRESULT hr = activator->QueryInterface(riid, ppvObject);
    activator->Release();
    return hr;
  }

  HRESULT STDMETHODCALLTYPE LockServer(BOOL /*fLock*/) override { return S_OK; }

 private:
  ~BesideActivatorClassFactory() = default;
  volatile LONG ref_count_;
};

using ActivatedEventHandlerInterface =
    ABI::Windows::Foundation::ITypedEventHandler<
        ABI::Windows::UI::Notifications::ToastNotification*, IInspectable*>;

// In-process Activated event handler for ToastNotification.
class ToastActivatedHandler final : public ActivatedEventHandlerInterface {
 public:
  ToastActivatedHandler() : ref_count_(1) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppvObject) override {
    if (!ppvObject) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IAgileObject) ||
        IsEqualIID(riid, __uuidof(ActivatedEventHandlerInterface))) {
      *ppvObject = static_cast<ActivatedEventHandlerInterface*>(this);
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
      ABI::Windows::UI::Notifications::IToastNotification* /*sender*/,
      IInspectable* args) override {
    std::wstring invoked_args = L"action=open_app";
    if (args) {
      Microsoft::WRL::ComPtr<
          ABI::Windows::UI::Notifications::IToastActivatedEventArgs>
          activated_args;
      if (SUCCEEDED(args->QueryInterface(IID_PPV_ARGS(&activated_args))) &&
          activated_args) {
        HSTRING raw_args = nullptr;
        if (SUCCEEDED(activated_args->get_Arguments(&raw_args)) && raw_args) {
          UINT32 len = 0;
          const wchar_t* buf = ::WindowsGetStringRawBuffer(raw_args, &len);
          if (buf && len > 0) {
            invoked_args.assign(buf, len);
          }
          ::WindowsDeleteString(raw_args);
        }
      }
    }
    if (g_toast_manager) {
      g_toast_manager->OnToastActivated(invoked_args);
    }
    return S_OK;
  }

 private:
  ~ToastActivatedHandler() = default;
  volatile LONG ref_count_;
};

}  // namespace

ToastManager::ToastManager() { g_toast_manager = this; }

ToastManager::~ToastManager() {
  Shutdown();
  if (g_toast_manager == this) {
    g_toast_manager = nullptr;
  }
}

ToastManager* ToastManager::GetInstance() { return g_toast_manager; }

bool ToastManager::Initialize(HWND notify_hwnd, UINT callback_msg) {
  notify_hwnd_ = notify_hwnd;
  callback_msg_ = callback_msg;

  const bool is_packaged = IsPackaged();
  if (!is_packaged) {
    ::SetCurrentProcessExplicitAppUserModelID(kAppUserModelId);
  }
  RegisterActivatorComServer();
  if (!is_packaged) {
    EnsureStartMenuShortcut();
  }

  ScopedHStringRef mgr_class(
      RuntimeClass_Windows_UI_Notifications_ToastNotificationManager);
  Microsoft::WRL::ComPtr<
      ABI::Windows::UI::Notifications::IToastNotificationManagerStatics>
      mgr_statics;
  HRESULT hr = ::RoGetActivationFactory(mgr_class.get(),
                                        IID_PPV_ARGS(&mgr_statics));
  if (FAILED(hr) || !mgr_statics) {
    return false;
  }

  if (is_packaged) {
    hr = mgr_statics->CreateToastNotifier(&notifier_);
  } else {
    ScopedHStringRef aumid_ref(kAppUserModelId);
    hr = mgr_statics->CreateToastNotifierWithId(aumid_ref.get(), &notifier_);
  }
  if (FAILED(hr) || !notifier_) {
    return false;
  }

  initialized_ = true;
  return true;
}

void ToastManager::Shutdown() {
  {
    std::lock_guard<std::mutex> lock(mutex_);
    active_toasts_.clear();
  }
  notifier_.Reset();
  if (com_reg_cookie_ != 0) {
    ::CoRevokeClassObject(com_reg_cookie_);
    com_reg_cookie_ = 0;
  }
  initialized_ = false;
}

bool ToastManager::RegisterActivatorComServer() {
  if (!IsPackaged()) {
    wchar_t exe_path[MAX_PATH];
    DWORD len = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
    if (len > 0 && len < MAX_PATH) {
      std::wstring subkey = L"Software\\Classes\\CLSID\\";
      subkey += ActiveToastActivatorClsidStr();
      subkey += L"\\LocalServer32";

      HKEY key = nullptr;
      if (::RegCreateKeyExW(HKEY_CURRENT_USER, subkey.c_str(), 0, nullptr,
                            REG_OPTION_NON_VOLATILE, KEY_WRITE, nullptr, &key,
                            nullptr) == ERROR_SUCCESS) {
        std::wstring cmd = L"\"";
        cmd.append(exe_path, len);
        cmd.append(L"\" --toast-activated");
        DWORD byte_len =
            static_cast<DWORD>((cmd.size() + 1) * sizeof(wchar_t));
        ::RegSetValueExW(key, nullptr, 0, REG_SZ,
                         reinterpret_cast<const BYTE*>(cmd.c_str()), byte_len);
        ::RegCloseKey(key);
      }
    }
  }

  BesideActivatorClassFactory* factory = new BesideActivatorClassFactory();
  HRESULT hr = ::CoRegisterClassObject(
      ActiveToastActivatorClsid(), static_cast<IClassFactory*>(factory),
      CLSCTX_LOCAL_SERVER, REGCLS_MULTIPLEUSE, &com_reg_cookie_);
  factory->Release();
  return SUCCEEDED(hr);
}

bool ToastManager::EnsureStartMenuShortcut() {
  wchar_t start_menu[MAX_PATH];
  if (FAILED(::SHGetFolderPathW(nullptr, CSIDL_PROGRAMS, nullptr, 0,
                                start_menu))) {
    return false;
  }

  std::wstring shortcut_path(start_menu);
  shortcut_path += L"\\Closr.lnk";

  wchar_t exe_path[MAX_PATH];
  DWORD len = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) {
    return false;
  }

  std::wstring exe_dir(exe_path, len);
  size_t slash_pos = exe_dir.find_last_of(L"\\/");
  if (slash_pos != std::wstring::npos) {
    exe_dir.resize(slash_pos);
  }

  Microsoft::WRL::ComPtr<IShellLinkW> shell_link;
  if (FAILED(::CoCreateInstance(CLSID_ShellLink, nullptr, CLSCTX_INPROC_SERVER,
                                IID_PPV_ARGS(&shell_link)))) {
    return false;
  }

  shell_link->SetPath(exe_path);
  shell_link->SetWorkingDirectory(exe_dir.c_str());
  shell_link->SetDescription(L"Closr — Fast. Private. Together.");

  Microsoft::WRL::ComPtr<IPropertyStore> prop_store;
  if (FAILED(shell_link.As(&prop_store))) {
    return false;
  }

  PROPVARIANT pv_id;
  if (SUCCEEDED(::InitPropVariantFromString(kAppUserModelId, &pv_id))) {
    prop_store->SetValue(PKEY_AppUserModel_ID, pv_id);
    ::PropVariantClear(&pv_id);
  }

  PROPVARIANT pv_clsid;
  if (SUCCEEDED(
          ::InitPropVariantFromCLSID(ActiveToastActivatorClsid(), &pv_clsid))) {
    prop_store->SetValue(PKEY_AppUserModel_ToastActivatorCLSID, pv_clsid);
    ::PropVariantClear(&pv_clsid);
  }

  prop_store->Commit();

  Microsoft::WRL::ComPtr<IPersistFile> persist_file;
  if (FAILED(shell_link.As(&persist_file))) {
    return false;
  }

  return SUCCEEDED(persist_file->Save(shortcut_path.c_str(), TRUE));
}

std::wstring ToastManager::EscapeXml(const std::wstring& input) {
  std::wstring out;
  out.reserve(input.size() + 16);
  for (wchar_t ch : input) {
    switch (ch) {
      case L'&':
        out += L"&amp;";
        break;
      case L'<':
        out += L"&lt;";
        break;
      case L'>':
        out += L"&gt;";
        break;
      case L'"':
        out += L"&quot;";
        break;
      case L'\'':
        out += L"&apos;";
        break;
      default:
        if (ch >= 0x20 || ch == L'\n' || ch == L'\t') {
          out.push_back(ch);
        }
        break;
    }
  }
  return out;
}

bool ToastManager::ShowXmlToast(const std::string& tag,
                                const std::wstring& xml) {
  if (!initialized_ || !notifier_) {
    return false;
  }

  ScopedHStringRef xml_class(RuntimeClass_Windows_Data_Xml_Dom_XmlDocument);
  Microsoft::WRL::ComPtr<IInspectable> inspectable_doc;
  if (FAILED(::RoActivateInstance(xml_class.get(), &inspectable_doc)) ||
      !inspectable_doc) {
    return false;
  }

  Microsoft::WRL::ComPtr<ABI::Windows::Data::Xml::Dom::IXmlDocument> xml_doc;
  Microsoft::WRL::ComPtr<ABI::Windows::Data::Xml::Dom::IXmlDocumentIO> xml_io;
  if (FAILED(inspectable_doc.As(&xml_doc)) ||
      FAILED(inspectable_doc.As(&xml_io))) {
    return false;
  }

  ScopedHStringRef xml_ref(xml.c_str());
  if (FAILED(xml_io->LoadXml(xml_ref.get()))) {
    return false;
  }

  ScopedHStringRef notif_class(
      RuntimeClass_Windows_UI_Notifications_ToastNotification);
  Microsoft::WRL::ComPtr<
      ABI::Windows::UI::Notifications::IToastNotificationFactory>
      notif_factory;
  if (FAILED(::RoGetActivationFactory(notif_class.get(),
                                      IID_PPV_ARGS(&notif_factory))) ||
      !notif_factory) {
    return false;
  }

  Microsoft::WRL::ComPtr<ABI::Windows::UI::Notifications::IToastNotification>
      toast;
  if (FAILED(notif_factory->CreateToastNotification(xml_doc.Get(), &toast)) ||
      !toast) {
    return false;
  }

  ToastActivatedHandler* handler = new ToastActivatedHandler();
  EventRegistrationToken token{};
  toast->add_Activated(handler, &token);
  handler->Release();

  if (!tag.empty()) {
    DismissToast(tag);
    std::lock_guard<std::mutex> lock(mutex_);
    active_toasts_[tag] = toast;
  }

  return SUCCEEDED(notifier_->Show(toast.Get()));
}

bool ToastManager::ShowIncomingTransferToast(const std::string& transfer_id,
                                             const std::wstring& title,
                                             const std::wstring& body,
                                             const std::wstring& attribution) {
  std::wstring id_w = EscapeXml(Utf16FromUtf8(transfer_id));
  std::wstring title_esc = EscapeXml(title);
  std::wstring body_esc = EscapeXml(body);
  std::wstring attr_esc = EscapeXml(attribution);

  std::wstring xml =
      L"<toast scenario=\"incomingCall\" launch=\"action=open_app&amp;transferId=" +
      id_w + L"\"><visual><binding template=\"ToastGeneric\"><text>" +
      title_esc + L"</text><text>" + body_esc + L"</text>";
  if (!attr_esc.empty()) {
    xml += L"<text placement=\"attribution\">" + attr_esc + L"</text>";
  }
  xml += L"</binding></visual><actions>"
         L"<action content=\"Accept\" arguments=\"action=accept&amp;transferId=" +
         id_w +
         L"\" activationType=\"foreground\"/>"
         L"<action content=\"Decline\" arguments=\"action=decline&amp;transferId=" +
         id_w +
         L"\" activationType=\"foreground\"/>"
         L"</actions></toast>";

  return ShowXmlToast(
      transfer_id.empty() ? "rx_incoming" : ("rx_" + transfer_id), xml);
}

bool ToastManager::ShowPendingSummaryToast(int pending_count) {
  std::wstring title =
      std::to_wstring(pending_count) + L" pending transfer requests";
  std::wstring body =
      L"Multiple devices are waiting to send you files. Click to review in Closr.";
  std::wstring xml =
      L"<toast launch=\"action=open_app\"><visual><binding template=\"ToastGeneric\">"
      L"<text>" +
      EscapeXml(title) + L"</text><text>" + EscapeXml(body) +
      L"</text></binding></visual><actions>"
      L"<action content=\"Review requests\" arguments=\"action=open_app\" activationType=\"foreground\"/>"
      L"</actions></toast>";

  return ShowXmlToast("rx_summary", xml);
}

bool ToastManager::ShowCompletionToast(const std::string& transfer_id,
                                       const std::wstring& title,
                                       const std::wstring& body,
                                       bool is_text,
                                       bool is_directory,
                                       const std::string& saved_path) {
  std::wstring id_w = EscapeXml(Utf16FromUtf8(transfer_id));
  std::wstring title_esc = EscapeXml(title);
  std::wstring body_esc = EscapeXml(body);
  std::wstring path_esc = EscapeXml(Utf16FromUtf8(saved_path));

  std::wstring xml =
      L"<toast launch=\"action=open_app&amp;transferId=" + id_w +
      L"\"><visual><binding template=\"ToastGeneric\"><text>" + title_esc +
      L"</text><text>" + body_esc + L"</text></binding></visual><actions>";

  if (is_text) {
    xml += L"<action content=\"Copy\" arguments=\"action=copy&amp;transferId=" +
           id_w +
           L"\" activationType=\"foreground\"/>"
           L"<action content=\"View\" arguments=\"action=view_text&amp;transferId=" +
           id_w + L"\" activationType=\"foreground\"/>";
  } else if (!path_esc.empty()) {
    if (!is_directory) {
      xml +=
          L"<action content=\"Open\" arguments=\"action=open_file&amp;transferId=" +
          id_w + L"&amp;path=" + path_esc +
          L"\" activationType=\"foreground\"/>";
    }
    xml +=
        L"<action content=\"Open folder\" arguments=\"action=open_folder&amp;transferId=" +
        id_w + L"&amp;path=" + path_esc +
        L"\" activationType=\"foreground\"/>";
  }

  xml += L"</actions></toast>";
  return ShowXmlToast(
      transfer_id.empty() ? "done_completion" : ("done_" + transfer_id), xml);
}

bool ToastManager::ShowFailureToast(const std::string& transfer_id,
                                    const std::wstring& title,
                                    const std::wstring& body) {
  std::wstring title_esc = EscapeXml(title);
  std::wstring body_esc = EscapeXml(body);
  std::wstring xml =
      L"<toast launch=\"action=open_app\"><visual><binding template=\"ToastGeneric\">"
      L"<text>" +
      title_esc + L"</text><text>" + body_esc +
      L"</text></binding></visual></toast>";

  return ShowXmlToast(
      transfer_id.empty() ? "fail_transfer" : ("fail_" + transfer_id), xml);
}

void ToastManager::DismissToast(const std::string& tag) {
  if (!initialized_ || !notifier_ || tag.empty()) {
    return;
  }
  Microsoft::WRL::ComPtr<ABI::Windows::UI::Notifications::IToastNotification>
      existing;
  {
    std::lock_guard<std::mutex> lock(mutex_);
    auto it = active_toasts_.find(tag);
    if (it == active_toasts_.end() && tag.rfind("rx_", 0) == 0) {
      it = active_toasts_.find(tag.substr(3));
    }
    if (it != active_toasts_.end()) {
      existing = it->second;
      active_toasts_.erase(it);
    }
  }
  if (existing) {
    notifier_->Hide(existing.Get());
  }
}

void ToastManager::OnToastActivated(const std::wstring& arguments) {
  std::string utf8_args = Utf8FromUtf16(arguments.c_str());
  if (utf8_args.empty()) {
    utf8_args = "action=open_app";
  }
  {
    std::lock_guard<std::mutex> lock(mutex_);
    pending_activations_.push_back(utf8_args);
  }
  if (notify_hwnd_ && callback_msg_ != 0) {
    ::PostMessageW(notify_hwnd_, callback_msg_, 0, 0);
  }
}

std::vector<std::string> ToastManager::TakePendingActivations() {
  std::vector<std::string> out;
  std::lock_guard<std::mutex> lock(mutex_);
  out.swap(pending_activations_);
  return out;
}
