#ifndef RUNNER_TOAST_MANAGER_H_
#define RUNNER_TOAST_MANAGER_H_

#include <windows.h>
#include <windows.ui.notifications.h>
#include <wrl/client.h>

#include <map>
#include <mutex>
#include <string>
#include <vector>

class ToastManager {
 public:
  ToastManager();
  ~ToastManager();

  // Initializes AUMID, Start Menu shortcut with ToastActivatorCLSID, and
  // COM NotificationActivator registration.
  bool Initialize(HWND notify_hwnd, UINT callback_msg);

  void Shutdown();

  // Shows an incoming transfer toast with Accept and Decline buttons.
  bool ShowIncomingTransferToast(const std::string& transfer_id,
                                 const std::wstring& title,
                                 const std::wstring& body,
                                 const std::wstring& attribution);

  // Shows a coalesced summary toast when multiple incoming requests are queued.
  bool ShowPendingSummaryToast(int pending_count);

  // Shows a completion toast for received files/folders or text messages.
  bool ShowCompletionToast(const std::string& transfer_id,
                           const std::wstring& title,
                           const std::wstring& body,
                           bool is_text,
                           bool is_directory,
                           const std::string& saved_path);

  // Shows a failure toast when a transfer fails.
  bool ShowFailureToast(const std::string& transfer_id,
                        const std::wstring& title,
                        const std::wstring& body);

  // Dismisses an active toast by its tag/transfer_id.
  void DismissToast(const std::string& tag);

  // Called by COM NotificationActivator or in-process Activated handler.
  void OnToastActivated(const std::wstring& arguments);

  // Returns and clears queued toast activation argument strings (UTF-8).
  std::vector<std::string> TakePendingActivations();

  static ToastManager* GetInstance();

 private:
  bool EnsureStartMenuShortcut();
  bool RegisterActivatorComServer();
  bool ShowXmlToast(const std::string& tag, const std::wstring& xml);

  static std::wstring EscapeXml(const std::wstring& input);

  HWND notify_hwnd_ = nullptr;
  UINT callback_msg_ = 0;
  bool initialized_ = false;
  DWORD com_reg_cookie_ = 0;

  Microsoft::WRL::ComPtr<ABI::Windows::UI::Notifications::IToastNotifier>
      notifier_;
  std::mutex mutex_;
  std::map<std::string,
           Microsoft::WRL::ComPtr<ABI::Windows::UI::Notifications::IToastNotification>>
      active_toasts_;
  std::vector<std::string> pending_activations_;
};

#endif  // RUNNER_TOAST_MANAGER_H_
