#include <windows.h>
#include <sddl.h>
#include <shlwapi.h>
#include <shobjidl.h>

#include <atomic>
#include <new>
#include <string>
#include <vector>

namespace {

// {C9D4E8F1-3A7B-4C2D-9E15-6F8A2B4C7D91}
constexpr CLSID kClsidBesideExplorerCommand = {
    0xC9D4E8F1,
    0x3A7B,
    0x4C2D,
    {0x9E, 0x15, 0x6F, 0x8A, 0x2B, 0x4C, 0x7D, 0x91}};

HMODULE g_hModule = nullptr;
std::atomic<long> g_dllRefCount{0};

std::wstring GetModuleDirectory() {
  wchar_t buf[MAX_PATH] = {};
  DWORD len = ::GetModuleFileNameW(g_hModule, buf, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) {
    return L"";
  }
  std::wstring path(buf, len);
  size_t pos = path.find_last_of(L"\\/");
  if (pos == std::wstring::npos) {
    return L"";
  }
  return path.substr(0, pos);
}

std::string Utf8FromUtf16(const wchar_t* wide) {
  if (!wide || *wide == L'\0') {
    return "";
  }
  int needed = ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, nullptr, 0, nullptr, nullptr);
  if (needed <= 1) {
    return "";
  }
  std::string out(static_cast<size_t>(needed - 1), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide, -1, out.data(), needed, nullptr, nullptr);
  return out;
}

std::wstring GetCurrentUserSidString() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return L"S-1-5-0";
  }
  DWORD size = 0;
  ::GetTokenInformation(token, TokenUser, nullptr, 0, &size);
  if (size == 0) {
    ::CloseHandle(token);
    return L"S-1-5-0";
  }
  std::vector<BYTE> buffer(size);
  std::wstring sid_str = L"S-1-5-0";
  if (::GetTokenInformation(token, TokenUser, buffer.data(), size, &size)) {
    TOKEN_USER* user = reinterpret_cast<TOKEN_USER*>(buffer.data());
    LPWSTR raw_sid = nullptr;
    if (::ConvertSidToStringSidW(user->User.Sid, &raw_sid) && raw_sid) {
      sid_str = raw_sid;
      ::LocalFree(raw_sid);
    }
  }
  ::CloseHandle(token);
  return sid_str;
}

bool TryWriteIpcPayloadOnce(const std::wstring& pipe_name,
                            const std::string& payload,
                            bool* write_ok) {
  HANDLE pipe = ::CreateFileW(
      pipe_name.c_str(),
      GENERIC_WRITE,
      0,
      nullptr,
      OPEN_EXISTING,
      SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION,
      nullptr);
  if (pipe == INVALID_HANDLE_VALUE) {
    return false;
  }
  DWORD bytes_written = 0;
  BOOL ok = ::WriteFile(
      pipe,
      payload.data(),
      static_cast<DWORD>(payload.size()),
      &bytes_written,
      nullptr);
  ::FlushFileBuffers(pipe);
  ::CloseHandle(pipe);
  *write_ok = (ok == TRUE);
  return true;
}

void ForwardPathsToStoreBeside(const std::string& payload) {
  if (payload.empty()) {
    return;
  }

  const std::wstring sid = GetCurrentUserSidString();
  const std::wstring mutex_name = L"Local\\Closr_Store_SingleInstance_Mutex_" + sid;
  const std::wstring pipe_name = L"\\\\.\\pipe\\Closr_Store_IPC_" + sid;

  ::AllowSetForegroundWindow(ASFW_ANY);

  HANDLE existing_mutex = ::OpenMutexW(SYNCHRONIZE, FALSE, mutex_name.c_str());
  if (existing_mutex != nullptr) {
    ::CloseHandle(existing_mutex);
  } else {
    const std::wstring dir = GetModuleDirectory();
    if (!dir.empty()) {
      const std::wstring exe_path = dir + L"\\Closr.exe";
      std::wstring cmd_line = L"\"" + exe_path + L"\"";
      STARTUPINFOW si{};
      si.cb = sizeof(si);
      PROCESS_INFORMATION pi{};
      if (::CreateProcessW(
              exe_path.c_str(),
              cmd_line.data(),
              nullptr,
              nullptr,
              FALSE,
              CREATE_UNICODE_ENVIRONMENT,
              nullptr,
              dir.c_str(),
              &si,
              &pi)) {
        ::CloseHandle(pi.hThread);
        ::CloseHandle(pi.hProcess);
      }
    }
  }

  const ULONGLONG start_tick = ::GetTickCount64();
  while (::GetTickCount64() - start_tick < 15000) {
    bool write_ok = false;
    if (TryWriteIpcPayloadOnce(pipe_name, payload, &write_ok)) {
      break;
    }
    if (::GetLastError() == ERROR_PIPE_BUSY) {
      ::WaitNamedPipeW(pipe_name.c_str(), 250);
      ::Sleep(2);
    } else {
      ::Sleep(20);
    }
  }
}

class BesideExplorerCommand final : public IExplorerCommand {
 public:
  BesideExplorerCommand() : ref_count_(1) { g_dllRefCount.fetch_add(1); }

  ~BesideExplorerCommand() { g_dllRefCount.fetch_sub(1); }

  // IUnknown
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
    if (!ppv) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IExplorerCommand)) {
      *ppv = static_cast<IExplorerCommand*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&ref_count_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    LONG count = ::InterlockedDecrement(&ref_count_);
    if (count == 0) {
      delete this;
    }
    return static_cast<ULONG>(count);
  }

  // IExplorerCommand
  HRESULT STDMETHODCALLTYPE GetTitle(IShellItemArray* /*psiItemArray*/,
                                     LPWSTR* ppszName) override {
    if (!ppszName) {
      return E_POINTER;
    }
    return ::SHStrDupW(L"Send with Closr", ppszName);
  }

  HRESULT STDMETHODCALLTYPE GetIcon(IShellItemArray* /*psiItemArray*/,
                                    LPWSTR* ppszIcon) override {
    if (!ppszIcon) {
      return E_POINTER;
    }
    const std::wstring dir = GetModuleDirectory();
    if (dir.empty()) {
      *ppszIcon = nullptr;
      return E_FAIL;
    }
    const std::wstring icon_ref = dir + L"\\Closr.exe,0";
    return ::SHStrDupW(icon_ref.c_str(), ppszIcon);
  }

  HRESULT STDMETHODCALLTYPE GetToolTip(IShellItemArray* /*psiItemArray*/,
                                       LPWSTR* ppszInfotip) override {
    if (ppszInfotip) {
      *ppszInfotip = nullptr;
    }
    return E_NOTIMPL;
  }

  HRESULT STDMETHODCALLTYPE GetCanonicalName(GUID* pguidCommandName) override {
    if (!pguidCommandName) {
      return E_POINTER;
    }
    *pguidCommandName = kClsidBesideExplorerCommand;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE GetState(IShellItemArray* psiItemArray,
                                     BOOL /*fOkToBeSlow*/,
                                     EXPCMDSTATE* pCmdState) override {
    if (!pCmdState) {
      return E_POINTER;
    }
    if (!psiItemArray) {
      *pCmdState = ECS_HIDDEN;
      return S_OK;
    }
    DWORD count = 0;
    if (FAILED(psiItemArray->GetCount(&count)) || count == 0) {
      *pCmdState = ECS_HIDDEN;
      return S_OK;
    }
    *pCmdState = ECS_ENABLED;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE Invoke(IShellItemArray* psiItemArray,
                                   IBindCtx* /*pbc*/) override {
    if (!psiItemArray) {
      return S_OK;
    }
    DWORD count = 0;
    if (FAILED(psiItemArray->GetCount(&count)) || count == 0) {
      return S_OK;
    }

    std::string payload;
    for (DWORD i = 0; i < count; ++i) {
      IShellItem* item = nullptr;
      if (SUCCEEDED(psiItemArray->GetItemAt(i, &item)) && item) {
        PWSTR fs_path = nullptr;
        if (SUCCEEDED(item->GetDisplayName(SIGDN_FILESYSPATH, &fs_path)) && fs_path) {
          std::string utf8 = Utf8FromUtf16(fs_path);
          if (!utf8.empty()) {
            payload += utf8;
            payload += "\n";
          }
          ::CoTaskMemFree(fs_path);
        }
        item->Release();
      }
    }

    ForwardPathsToStoreBeside(payload);
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE GetFlags(EXPCMDFLAGS* pFlags) override {
    if (!pFlags) {
      return E_POINTER;
    }
    *pFlags = ECF_DEFAULT;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE EnumSubCommands(IEnumExplorerCommand** ppEnum) override {
    if (ppEnum) {
      *ppEnum = nullptr;
    }
    return E_NOTIMPL;
  }

 private:
  LONG ref_count_;
};

class BesideClassFactory final : public IClassFactory {
 public:
  BesideClassFactory() : ref_count_(1) { g_dllRefCount.fetch_add(1); }

  ~BesideClassFactory() { g_dllRefCount.fetch_sub(1); }

  // IUnknown
  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid, void** ppv) override {
    if (!ppv) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IClassFactory)) {
      *ppv = static_cast<IClassFactory*>(this);
      AddRef();
      return S_OK;
    }
    *ppv = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&ref_count_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    LONG count = ::InterlockedDecrement(&ref_count_);
    if (count == 0) {
      delete this;
    }
    return static_cast<ULONG>(count);
  }

  // IClassFactory
  HRESULT STDMETHODCALLTYPE CreateInstance(IUnknown* pUnkOuter,
                                           REFIID riid,
                                           void** ppv) override {
    if (!ppv) {
      return E_POINTER;
    }
    *ppv = nullptr;
    if (pUnkOuter != nullptr) {
      return CLASS_E_NOAGGREGATION;
    }
    BesideExplorerCommand* cmd = new (std::nothrow) BesideExplorerCommand();
    if (!cmd) {
      return E_OUTOFMEMORY;
    }
    HRESULT hr = cmd->QueryInterface(riid, ppv);
    cmd->Release();
    return hr;
  }

  HRESULT STDMETHODCALLTYPE LockServer(BOOL fLock) override {
    if (fLock) {
      g_dllRefCount.fetch_add(1);
    } else {
      g_dllRefCount.fetch_sub(1);
    }
    return S_OK;
  }

 private:
  LONG ref_count_;
};

}  // namespace

BOOL APIENTRY DllMain(HMODULE hModule, DWORD reason, LPVOID /*reserved*/) {
  if (reason == DLL_PROCESS_ATTACH) {
    g_hModule = hModule;
    ::DisableThreadLibraryCalls(hModule);
  }
  return TRUE;
}

STDAPI DllGetClassObject(REFCLSID rclsid, REFIID riid, LPVOID* ppv) {
  if (!ppv) {
    return E_POINTER;
  }
  *ppv = nullptr;
  if (!IsEqualCLSID(rclsid, kClsidBesideExplorerCommand)) {
    return CLASS_E_CLASSNOTAVAILABLE;
  }
  BesideClassFactory* factory = new (std::nothrow) BesideClassFactory();
  if (!factory) {
    return E_OUTOFMEMORY;
  }
  HRESULT hr = factory->QueryInterface(riid, ppv);
  factory->Release();
  return hr;
}

STDAPI DllCanUnloadNow() {
  return g_dllRefCount.load() == 0 ? S_OK : S_FALSE;
}
