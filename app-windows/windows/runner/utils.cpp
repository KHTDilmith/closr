#include "utils.h"

#include <appmodel.h>
#include <flutter_windows.h>
#include <io.h>
#include <roapi.h>
#include <sddl.h>
#include <shlobj.h>
#include <stdio.h>
#include <windows.h>
#include <windows.applicationmodel.h>
#include <windows.applicationmodel.activation.h>
#include <windows.storage.h>
#include <winstring.h>
#include <wrl/client.h>

#include <iostream>

bool IsPackaged() {
  UINT32 length = 0;
  LONG rc = ::GetCurrentPackageFullName(&length, nullptr);
  return rc != APPMODEL_ERROR_NO_PACKAGE;
}

bool IsPackagedStartupTaskActivation() {
  if (!IsPackaged()) {
    return false;
  }

  static constexpr wchar_t kAppInstanceClass[] =
      L"Windows.ApplicationModel.AppInstance";
  HSTRING_HEADER header{};
  HSTRING class_name = nullptr;
  if (FAILED(::WindowsCreateStringReference(
          kAppInstanceClass, static_cast<UINT32>(wcslen(kAppInstanceClass)),
          &header, &class_name))) {
    return false;
  }

  Microsoft::WRL::ComPtr<ABI::Windows::ApplicationModel::IAppInstanceStatics>
      statics;
  if (FAILED(::RoGetActivationFactory(class_name, IID_PPV_ARGS(&statics))) ||
      !statics) {
    return false;
  }

  Microsoft::WRL::ComPtr<
      ABI::Windows::ApplicationModel::Activation::IActivatedEventArgs>
      activated_args;
  if (FAILED(statics->GetActivatedEventArgs(&activated_args)) ||
      !activated_args) {
    return false;
  }

  ABI::Windows::ApplicationModel::Activation::ActivationKind kind =
      ABI::Windows::ApplicationModel::Activation::ActivationKind_Launch;
  if (FAILED(activated_args->get_Kind(&kind))) {
    return false;
  }

  return kind ==
         ABI::Windows::ApplicationModel::Activation::ActivationKind_StartupTask;
}

std::wstring GetPackagedLocalStatePath() {
  if (!IsPackaged()) {
    return std::wstring();
  }

  static constexpr wchar_t kAppDataClass[] = L"Windows.Storage.ApplicationData";
  HSTRING_HEADER header{};
  HSTRING class_name = nullptr;
  if (SUCCEEDED(::WindowsCreateStringReference(
          kAppDataClass, static_cast<UINT32>(wcslen(kAppDataClass)), &header,
          &class_name))) {
    Microsoft::WRL::ComPtr<ABI::Windows::Storage::IApplicationDataStatics>
        statics;
    if (SUCCEEDED(::RoGetActivationFactory(class_name, IID_PPV_ARGS(&statics))) &&
        statics) {
      Microsoft::WRL::ComPtr<ABI::Windows::Storage::IApplicationData> app_data;
      if (SUCCEEDED(statics->get_Current(&app_data)) && app_data) {
        Microsoft::WRL::ComPtr<ABI::Windows::Storage::IStorageFolder>
            local_folder;
        if (SUCCEEDED(app_data->get_LocalFolder(&local_folder)) &&
            local_folder) {
          Microsoft::WRL::ComPtr<ABI::Windows::Storage::IStorageItem> item;
          if (SUCCEEDED(local_folder.As(&item)) && item) {
            HSTRING path_hstr = nullptr;
            if (SUCCEEDED(item->get_Path(&path_hstr)) && path_hstr) {
              UINT32 len = 0;
              const wchar_t* buf = ::WindowsGetStringRawBuffer(path_hstr, &len);
              std::wstring out = (buf && len > 0) ? std::wstring(buf, len)
                                                  : std::wstring();
              ::WindowsDeleteString(path_hstr);
              if (!out.empty()) {
                return out;
              }
            }
          }
        }
      }
    }
  }

  PWSTR local_app_data = nullptr;
  if (SUCCEEDED(::SHGetKnownFolderPath(FOLDERID_LocalAppData, 0, nullptr,
                                       &local_app_data)) &&
      local_app_data != nullptr) {
    std::wstring fallback(local_app_data);
    ::CoTaskMemFree(local_app_data);
    fallback += L"\\ClosrStore";
    return fallback;
  }

  return std::wstring();
}

void CreateAndAttachConsole() {
  if (::AllocConsole()) {
    FILE *unused;
    if (freopen_s(&unused, "CONOUT$", "w", stdout)) {
      _dup2(_fileno(stdout), 1);
    }
    if (freopen_s(&unused, "CONOUT$", "w", stderr)) {
      _dup2(_fileno(stdout), 2);
    }
    std::ios::sync_with_stdio();
    FlutterDesktopResyncOutputStreams();
  }
}

std::vector<std::string> GetCommandLineArguments() {
  // Convert the UTF-16 command line arguments to UTF-8 for the Engine to use.
  int argc;
  wchar_t** argv = ::CommandLineToArgvW(::GetCommandLineW(), &argc);
  if (argv == nullptr) {
    return std::vector<std::string>();
  }

  std::vector<std::string> command_line_arguments;

  // Skip the first argument as it's the binary name.
  for (int i = 1; i < argc; i++) {
    std::wstring arg_w(argv[i]);
    // Resolve relative file/folder paths before changing the working directory.
    if (!arg_w.empty() && arg_w[0] != L'-') {
      DWORD attrs = ::GetFileAttributesW(arg_w.c_str());
      if (attrs != INVALID_FILE_ATTRIBUTES) {
        wchar_t full_path[32768];
        DWORD len = ::GetFullPathNameW(arg_w.c_str(), 32768, full_path, nullptr);
        if (len > 0 && len < 32768) {
          arg_w.assign(full_path, len);
        }
      }
    }
    command_line_arguments.push_back(Utf8FromUtf16(arg_w.c_str()));
  }

  ::LocalFree(argv);

  return command_line_arguments;
}

std::string Utf8FromUtf16(const wchar_t* utf16_string) {
  if (utf16_string == nullptr) {
    return std::string();
  }
  // First, find the length of the string with a safe upper bound (CWE-126).
  // UNICODE_STRING_MAX_CHARS (32767) is the maximum length of a UNICODE_STRING.
  int input_length = static_cast<int>(wcsnlen(utf16_string, UNICODE_STRING_MAX_CHARS));
  if (input_length == 0) {
    return std::string();
  }
  // Now use that bounded length to determine the required buffer size.
  // When an explicit length is passed, WideCharToMultiByte does not include
  // the null terminator in its returned size.
  int target_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, nullptr, 0, nullptr, nullptr);
  std::string utf8_string;
  if (target_length <= 0 || static_cast<size_t>(target_length) > utf8_string.max_size()) {
    return utf8_string;
  }
  utf8_string.resize(target_length);
  int converted_length = ::WideCharToMultiByte(
      CP_UTF8, WC_ERR_INVALID_CHARS, utf16_string,
      input_length, utf8_string.data(), target_length, nullptr, nullptr);
  if (converted_length == 0) {
    return std::string();
  }
  return utf8_string;
}

std::wstring Utf16FromUtf8(const std::string& utf8_string) {
  if (utf8_string.empty()) {
    return std::wstring();
  }
  int target_length = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8_string.data(),
      static_cast<int>(utf8_string.size()), nullptr, 0);
  if (target_length <= 0) {
    return std::wstring();
  }
  std::wstring utf16_string(static_cast<size_t>(target_length), L'\0');
  int converted_length = ::MultiByteToWideChar(
      CP_UTF8, MB_ERR_INVALID_CHARS, utf8_string.data(),
      static_cast<int>(utf8_string.size()), utf16_string.data(), target_length);
  if (converted_length == 0) {
    return std::wstring();
  }
  return utf16_string;
}

void SetWorkingDirectoryToExecutableDir() {
  wchar_t exe_path[MAX_PATH];
  DWORD len = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
  if (len == 0 || len >= MAX_PATH) {
    return;
  }
  std::wstring dir(exe_path, len);
  size_t pos = dir.find_last_of(L"\\/");
  if (pos != std::wstring::npos) {
    dir.resize(pos);
    ::SetCurrentDirectoryW(dir.c_str());
  }
}

std::wstring GetCurrentUserSidString() {
  HANDLE token = nullptr;
  if (!::OpenProcessToken(::GetCurrentProcess(), TOKEN_QUERY, &token)) {
    return L"DefaultUser";
  }

  DWORD size = 0;
  ::GetTokenInformation(token, TokenUser, nullptr, 0, &size);
  if (size == 0) {
    ::CloseHandle(token);
    return L"DefaultUser";
  }

  std::vector<BYTE> buffer(size);
  if (!::GetTokenInformation(token, TokenUser, buffer.data(), size, &size)) {
    ::CloseHandle(token);
    return L"DefaultUser";
  }
  ::CloseHandle(token);

  PTOKEN_USER token_user = reinterpret_cast<PTOKEN_USER>(buffer.data());
  LPWSTR sid_string = nullptr;
  if (!::ConvertSidToStringSidW(token_user->User.Sid, &sid_string)) {
    return L"DefaultUser";
  }

  std::wstring result(sid_string);
  ::LocalFree(sid_string);
  return result;
}

std::wstring GetSingleInstanceMutexName() {
  if (IsPackaged()) {
    return L"Local\\Closr_Store_SingleInstance_Mutex_" +
           GetCurrentUserSidString();
  }
  return L"Local\\Closr_SingleInstance_Mutex_" + GetCurrentUserSidString();
}

std::wstring GetLocalIpcPipeName() {
  if (IsPackaged()) {
    return L"\\\\.\\pipe\\Closr_Store_IPC_" + GetCurrentUserSidString();
  }
  return L"\\\\.\\pipe\\Closr_IPC_" + GetCurrentUserSidString();
}

namespace {

bool TrySendIpcPayloadOnce(const std::wstring& pipe_name,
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

}  // namespace

bool SendArgsToRunningInstance(const std::vector<std::string>& args) {
  std::wstring pipe_name = GetLocalIpcPipeName();

    // Build newline-separated UTF-8 payload. If no args, send "--show" so
  // launching Beside a second time brings the existing window to foreground.
  std::string payload;
  if (args.empty()) {
    payload = "--show\n";
  } else {
    for (const auto& arg : args) {
      payload += arg;
      payload += "\n";
    }
  }

  if (IsPackaged()) {
    const ULONGLONG start_tick = ::GetTickCount64();
    while (::GetTickCount64() - start_tick < 15000) {
      bool write_ok = false;
      if (TrySendIpcPayloadOnce(pipe_name, payload, &write_ok)) {
        return write_ok;
      }

      if (::GetLastError() == ERROR_PIPE_BUSY) {
        ::WaitNamedPipeW(pipe_name.c_str(), 250);
        ::Sleep(2);
      } else {
        ::Sleep(10);
      }
    }

    return false;
  }

  for (int attempt = 0; attempt < 40; ++attempt) {
    bool write_ok = false;
    if (TrySendIpcPayloadOnce(pipe_name, payload, &write_ok)) {
      return write_ok;
    }

    if (::GetLastError() == ERROR_PIPE_BUSY) {
      ::WaitNamedPipeW(pipe_name.c_str(), 500);
    } else {
      ::Sleep(100);
    }
  }

  return false;
}
