#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <sddl.h>
#include <windows.h>

#include <algorithm>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Harden DLL search order against CWD DLL preloading (CWE-427).
  ::SetDllDirectoryW(L"");
  ::SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_APPLICATION_DIR |
                             LOAD_LIBRARY_SEARCH_SYSTEM32 |
                             LOAD_LIBRARY_SEARCH_USER_DIRS);

  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Resolve any relative file/folder arguments before changing CWD.
  std::vector<std::string> command_line_arguments = GetCommandLineArguments();

  // Ensure working directory is the executable directory even when launched
  // from HKCU\...\Run or Explorer context menu.
  SetWorkingDirectoryToExecutableDir();

  // Single-instance check scoped to the current Windows user SID.
  std::wstring mutex_name = GetSingleInstanceMutexName();
  std::wstring user_sid = GetCurrentUserSidString();
  PSECURITY_DESCRIPTOR sd = nullptr;
  SECURITY_ATTRIBUTES sa{};
  sa.nLength = sizeof(SECURITY_ATTRIBUTES);
  sa.bInheritHandle = FALSE;
  std::wstring sddl = L"D:P(A;;GA;;;" + user_sid + L")";
  if (::ConvertStringSecurityDescriptorToSecurityDescriptorW(
          sddl.c_str(), SDDL_REVISION_1, &sd, nullptr)) {
    sa.lpSecurityDescriptor = sd;
  }

  HANDLE single_instance_mutex = ::CreateMutexW(
      sa.lpSecurityDescriptor ? &sa : nullptr, FALSE, mutex_name.c_str());
  if (sd) {
    ::LocalFree(sd);
  }

  if (single_instance_mutex != nullptr &&
      ::GetLastError() == ERROR_ALREADY_EXISTS) {
    // Allow the existing primary instance to bring its window to the foreground.
    ::AllowSetForegroundWindow(ASFW_ANY);
    SendArgsToRunningInstance(command_line_arguments);
    ::CloseHandle(single_instance_mutex);
    return EXIT_SUCCESS;
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  bool start_minimized =
      std::find(command_line_arguments.begin(), command_line_arguments.end(),
                "--minimized") != command_line_arguments.end();
  if (!start_minimized && IsPackagedStartupTaskActivation()) {
    start_minimized = true;
    command_line_arguments.push_back("--minimized");
  }

  flutter::DartProject project(L"data");
  project.set_dart_entrypoint_arguments(command_line_arguments);

  FlutterWindow window(project, start_minimized, command_line_arguments);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1200, 800);
  if (!window.Create(L"Closr", origin, size)) {
    if (single_instance_mutex) {
      ::CloseHandle(single_instance_mutex);
    }
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  if (single_instance_mutex) {
    ::CloseHandle(single_instance_mutex);
  }
  ::CoUninitialize();
  return EXIT_SUCCESS;
}
