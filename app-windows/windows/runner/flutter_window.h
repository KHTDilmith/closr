#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include "store_license_manager.h"
#include "toast_manager.h"
#include "win32_window.h"

// A window that hosts a Flutter view, system tray icon, toast manager, and
// local IPC pipe.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  FlutterWindow(const flutter::DartProject& project,
                bool start_minimized,
                std::vector<std::string> initial_args);
  virtual ~FlutterWindow();

  // Shows and brings the window to the foreground.
  void ShowAndActivateWindow();

  // Hides the window to the system tray without quitting.
  void HideToTray();

  // Trims working set pages via Win32 SetProcessWorkingSetSize.
  void TrimWorkingSet();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void InitTrayIcon();
  void RemoveTrayIcon();
  void UpdateTrayTooltip(const std::wstring& tooltip);
  void ShowTrayBalloon(const std::wstring& title, const std::wstring& body);
  void ShowTrayContextMenu();
  void InvokeDartTrayAction(const std::string& action, int64_t timestamp = 0);

  void StartIpcServer();
  void StopIpcServer();
  void RunIpcServerLoop();
  void HandlePendingIpcPayloads();
  void HandlePendingToastActivations();

  // One-shot working set trimming when hidden in the system tray.
  void ScheduleTrimWorkingSetTimer();
  void CancelTrimWorkingSetTimer();

  static bool GetStartWithWindows();
  static bool SetStartWithWindows(bool enabled);
  static bool GetExplorerContextMenuEnabled();
  static bool SetExplorerContextMenuEnabled(bool enabled);

  // The project to run.
  flutter::DartProject project_;

  bool start_minimized_ = false;
  bool is_quitting_ = false;
  bool dart_ready_for_ipc_ = false;
  bool tray_initialized_ = false;
  bool trim_timer_active_ = false;
  bool tray_receiving_paused_ = false;
  bool tray_auto_accept_ = false;
  std::wstring tray_update_version_;
  std::wstring tray_tooltip_ = L"Closr — Ready to receive";
  NOTIFYICONDATAW nid_{};
  UINT wm_taskbar_created_ = 0;

  StoreLicenseManager store_license_manager_;
  ToastManager toast_manager_;
  std::vector<std::string> initial_args_;

  // Local IPC named pipe server for single-instance / Explorer context menu.
  std::atomic<bool> ipc_running_{false};
  HANDLE ipc_stop_event_ = nullptr;
  std::thread ipc_thread_;
  std::mutex ipc_mutex_;
  std::vector<std::vector<std::string>> pending_ipc_batches_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Method channel for native window, tray, and toast management.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> window_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
