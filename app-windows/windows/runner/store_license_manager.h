#ifndef RUNNER_STORE_LICENSE_MANAGER_H_
#define RUNNER_STORE_LICENSE_MANAGER_H_

#include <flutter/binary_messenger.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windows.h>
#include <windows.services.store.h>
#include <wrl/client.h>

#include <atomic>
#include <cstdint>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

class StoreLicenseManager {
 public:
  struct PendingResult {
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
        method_result;
    std::string state;
    bool is_owned = false;
    std::string sku_store_id;
    int64_t error_code = 0;
    std::string error_message;
  };

  struct CallbackState {
    std::mutex mutex;
    HWND hwnd = nullptr;
    UINT callback_msg = 0;
    bool shutdown = false;
    std::atomic<bool> offline_licenses_changed{false};
    std::vector<PendingResult> pending_results;
  };

  StoreLicenseManager();
  ~StoreLicenseManager();

  // Initializes the com.beside.app/store method channel and binds to |hwnd|.
  void Initialize(HWND hwnd, UINT callback_msg,
                  flutter::BinaryMessenger* messenger);

  // Detaches COM event handlers and cancels delivery of pending callbacks.
  void Shutdown();

  // Dispatches queued async Store completions and license-change notifications
  // on the Flutter platform thread.
  void HandleWindowCallback();

 private:
  bool EnsureStoreContext(HRESULT* out_hr);
  void StartGetAppLicense(
      const std::string& store_id,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void StartRequestPurchase(
      const std::string& store_id,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void CompleteImmediately(
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
      const std::string& state, bool is_owned, const std::string& sku_store_id,
      HRESULT hr, const std::string& error_message);

  HWND hwnd_ = nullptr;
  UINT callback_msg_ = 0;
  std::shared_ptr<CallbackState> callback_state_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      store_channel_;
  Microsoft::WRL::ComPtr<ABI::Windows::Services::Store::IStoreContext>
      store_context_;
  EventRegistrationToken offline_licenses_token_{};
  bool offline_licenses_subscribed_ = false;
};

#endif  // RUNNER_STORE_LICENSE_MANAGER_H_
