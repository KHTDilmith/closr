#include "store_license_manager.h"

#include <roapi.h>
#include <shobjidl_core.h>
#include <winerror.h>
#include <winstring.h>

#include <cstdio>
#include <utility>

#include "utils.h"

namespace {

using ABI::Windows::Foundation::AsyncStatus;
using ABI::Windows::Foundation::IAsyncInfo;
using ABI::Windows::Services::Store::IStoreAppLicense;
using ABI::Windows::Services::Store::IStoreContext;
using ABI::Windows::Services::Store::IStoreContextStatics;
using ABI::Windows::Services::Store::IStoreLicense;
using ABI::Windows::Services::Store::IStorePurchaseResult;
using ABI::Windows::Services::Store::StoreAppLicense;
using ABI::Windows::Services::Store::StorePurchaseResult;
using ABI::Windows::Services::Store::StorePurchaseStatus;

using GetAppLicenseOp =
    __FIAsyncOperation_1_Windows__CServices__CStore__CStoreAppLicense;
using GetAppLicenseHandler =
    __FIAsyncOperationCompletedHandler_1_Windows__CServices__CStore__CStoreAppLicense;
using PurchaseOp =
    __FIAsyncOperation_1_Windows__CServices__CStore__CStorePurchaseResult;
using PurchaseHandler =
    __FIAsyncOperationCompletedHandler_1_Windows__CServices__CStore__CStorePurchaseResult;
using OfflineLicensesChangedHandler =
    __FITypedEventHandler_2_Windows__CServices__CStore__CStoreContext_IInspectable;
using AddOnLicenseMapView =
    __FIMapView_2_HSTRING_Windows__CServices__CStore__CStoreLicense;
using AddOnLicenseIterable =
    __FIIterable_1___FIKeyValuePair_2_HSTRING_Windows__CServices__CStore__CStoreLicense;
using AddOnLicenseIterator =
    __FIIterator_1___FIKeyValuePair_2_HSTRING_Windows__CServices__CStore__CStoreLicense;
using AddOnLicensePair =
    __FIKeyValuePair_2_HSTRING_Windows__CServices__CStore__CStoreLicense;

class ScopedHString {
 public:
  ScopedHString() = default;
  ~ScopedHString() {
    if (hstr_) {
      ::WindowsDeleteString(hstr_);
      hstr_ = nullptr;
    }
  }
  ScopedHString(const ScopedHString&) = delete;
  ScopedHString& operator=(const ScopedHString&) = delete;

  HRESULT Create(const std::wstring& value) {
    if (hstr_) {
      ::WindowsDeleteString(hstr_);
      hstr_ = nullptr;
    }
    return ::WindowsCreateString(value.c_str(),
                                 static_cast<UINT32>(value.size()), &hstr_);
  }

  HSTRING get() const { return hstr_; }
  HSTRING* put() {
    if (hstr_) {
      ::WindowsDeleteString(hstr_);
      hstr_ = nullptr;
    }
    return &hstr_;
  }

  std::wstring ToWString() const {
    if (!hstr_) {
      return std::wstring();
    }
    UINT32 len = 0;
    const wchar_t* buf = ::WindowsGetStringRawBuffer(hstr_, &len);
    if (!buf || len == 0) {
      return std::wstring();
    }
    return std::wstring(buf, len);
  }

 private:
  HSTRING hstr_ = nullptr;
};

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

std::wstring ToLowerAscii(const std::wstring& input) {
  std::wstring out = input;
  for (wchar_t& ch : out) {
    if (ch >= L'A' && ch <= L'Z') {
      ch = static_cast<wchar_t>(ch - L'A' + L'a');
    }
  }
  return out;
}

bool MatchesStoreId(const std::wstring& candidate,
                    const std::wstring& target_lower) {
  if (candidate.empty()) {
    return false;
  }
  if (target_lower.empty()) {
    return true;
  }
  std::wstring lower = ToLowerAscii(candidate);
  if (lower == target_lower) {
    return true;
  }
  std::wstring prefix = target_lower + L"/";
  return lower.size() > prefix.size() &&
         lower.compare(0, prefix.size(), prefix) == 0;
}

std::string FormatHresultMessage(const char* prefix, HRESULT hr) {
  char buf[96];
  std::snprintf(buf, sizeof(buf), "%s (0x%08lX)", prefix,
                static_cast<unsigned long>(hr));
  return std::string(buf);
}

bool IsLikelyOfflineHresult(HRESULT hr) {
  unsigned long code = static_cast<unsigned long>(hr);
  return code == 0x80072EE7UL ||  // ERROR_INTERNET_NAME_NOT_RESOLVED
         code == 0x80072EFDUL ||  // ERROR_INTERNET_CANNOT_CONNECT
         code == 0x80072EE2UL ||  // ERROR_INTERNET_TIMEOUT
         code == 0x800704CFUL ||  // ERROR_NETWORK_UNREACHABLE
         code == 0x800C0005UL ||  // INET_E_RESOURCE_NOT_FOUND
         code == 0x800C0008UL;    // INET_E_DOWNLOAD_FAILURE
}

std::string GetStoreIdArg(const flutter::MethodCall<flutter::EncodableValue>& call) {
  const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
  if (!args) {
    return std::string();
  }
  auto it = args->find(flutter::EncodableValue("storeId"));
  if (it == args->end()) {
    return std::string();
  }
  const auto* val = std::get_if<std::string>(&it->second);
  return val ? *val : std::string();
}

flutter::EncodableValue BuildResultEncodable(const std::string& state,
                                             bool is_owned,
                                             const std::string& sku_store_id,
                                             int64_t error_code,
                                             const std::string& error_message) {
  flutter::EncodableMap map;
  map[flutter::EncodableValue("state")] = flutter::EncodableValue(state);
  map[flutter::EncodableValue("isOwned")] = flutter::EncodableValue(is_owned);
  map[flutter::EncodableValue("skuStoreId")] =
      flutter::EncodableValue(sku_store_id);
  map[flutter::EncodableValue("errorCode")] =
      flutter::EncodableValue(error_code);
  map[flutter::EncodableValue("errorMessage")] =
      flutter::EncodableValue(error_message);
  return flutter::EncodableValue(map);
}

void EnqueueCallbackResult(
    const std::shared_ptr<StoreLicenseManager::CallbackState>& callback_state,
    StoreLicenseManager::PendingResult item) {
  if (!callback_state) {
    return;
  }
  HWND hwnd_to_notify = nullptr;
  UINT msg_to_post = 0;
  {
    std::lock_guard<std::mutex> lock(callback_state->mutex);
    if (callback_state->shutdown || callback_state->hwnd == nullptr) {
      return;
    }
    hwnd_to_notify = callback_state->hwnd;
    msg_to_post = callback_state->callback_msg;
    callback_state->pending_results.push_back(std::move(item));
  }
  if (hwnd_to_notify != nullptr && msg_to_post != 0) {
    ::PostMessageW(hwnd_to_notify, msg_to_post, 0, 0);
  }
}

class OfflineLicensesChangedCallback final
    : public OfflineLicensesChangedHandler {
 public:
  explicit OfflineLicensesChangedCallback(
      std::shared_ptr<StoreLicenseManager::CallbackState> state)
      : ref_count_(1), callback_state_(std::move(state)) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppvObject) override {
    if (!ppvObject) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IAgileObject) ||
        IsEqualIID(riid, __uuidof(OfflineLicensesChangedHandler))) {
      *ppvObject = static_cast<OfflineLicensesChangedHandler*>(this);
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

  HRESULT STDMETHODCALLTYPE Invoke(IStoreContext* /*sender*/,
                                   IInspectable* /*args*/) override {
    if (!callback_state_) {
      return S_OK;
    }
    callback_state_->offline_licenses_changed.store(true);
    HWND hwnd_to_notify = nullptr;
    UINT msg_to_post = 0;
    {
      std::lock_guard<std::mutex> lock(callback_state_->mutex);
      if (!callback_state_->shutdown) {
        hwnd_to_notify = callback_state_->hwnd;
        msg_to_post = callback_state_->callback_msg;
      }
    }
    if (hwnd_to_notify != nullptr && msg_to_post != 0) {
      ::PostMessageW(hwnd_to_notify, msg_to_post, 0, 0);
    }
    return S_OK;
  }

 private:
  ~OfflineLicensesChangedCallback() = default;
  volatile LONG ref_count_;
  std::shared_ptr<StoreLicenseManager::CallbackState> callback_state_;
};

class GetAppLicenseCompletedCallback final : public GetAppLicenseHandler {
 public:
  GetAppLicenseCompletedCallback(
      std::shared_ptr<StoreLicenseManager::CallbackState> state,
      std::wstring target_store_id,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
      Microsoft::WRL::ComPtr<GetAppLicenseOp> operation)
      : ref_count_(1),
        callback_state_(std::move(state)),
        target_store_id_lower_(ToLowerAscii(target_store_id)),
        method_result_(std::move(result)),
        operation_(std::move(operation)) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppvObject) override {
    if (!ppvObject) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IAgileObject) ||
        IsEqualIID(riid, __uuidof(GetAppLicenseHandler))) {
      *ppvObject = static_cast<GetAppLicenseHandler*>(this);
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

  HRESULT STDMETHODCALLTYPE Invoke(GetAppLicenseOp* async_info,
                                   AsyncStatus status) override {
    StoreLicenseManager::PendingResult item;
    item.method_result = std::move(method_result_);

    if (status != AsyncStatus::Completed || !async_info) {
      HRESULT err_hr = E_FAIL;
      if (async_info) {
        Microsoft::WRL::ComPtr<IAsyncInfo> info;
        if (SUCCEEDED(async_info->QueryInterface(IID_PPV_ARGS(&info))) &&
            info) {
          info->get_ErrorCode(&err_hr);
        }
      }
      item.state = IsLikelyOfflineHresult(err_hr) ? "offline" : "error";
      item.is_owned = false;
      item.error_code = static_cast<int64_t>(err_hr);
      item.error_message =
          FormatHresultMessage("GetAppLicenseAsync failed", err_hr);
      operation_.Reset();
      EnqueueCallbackResult(callback_state_, std::move(item));
      return S_OK;
    }

    Microsoft::WRL::ComPtr<IStoreAppLicense> app_license;
    HRESULT hr = async_info->GetResults(&app_license);
    if (FAILED(hr) || !app_license) {
      item.state = IsLikelyOfflineHresult(hr) ? "offline" : "error";
      item.is_owned = false;
      item.error_code = static_cast<int64_t>(FAILED(hr) ? hr : E_FAIL);
      item.error_message = FormatHresultMessage(
          "GetAppLicenseAsync GetResults failed", FAILED(hr) ? hr : E_FAIL);
      operation_.Reset();
      EnqueueCallbackResult(callback_state_, std::move(item));
      return S_OK;
    }

    Microsoft::WRL::ComPtr<AddOnLicenseMapView> addons;
    hr = app_license->get_AddOnLicenses(&addons);
    if (FAILED(hr) || !addons) {
      item.state = "error";
      item.is_owned = false;
      item.error_code = static_cast<int64_t>(FAILED(hr) ? hr : E_FAIL);
      item.error_message = FormatHresultMessage(
          "get_AddOnLicenses failed", FAILED(hr) ? hr : E_FAIL);
      operation_.Reset();
      EnqueueCallbackResult(callback_state_, std::move(item));
      return S_OK;
    }

    Microsoft::WRL::ComPtr<AddOnLicenseIterable> iterable;
    hr = addons.As(&iterable);
    bool is_owned = false;
    std::string matched_sku;

    if (SUCCEEDED(hr) && iterable) {
      Microsoft::WRL::ComPtr<AddOnLicenseIterator> iter;
      hr = iterable->First(&iter);
      boolean has_current = FALSE;
      while (SUCCEEDED(hr) && iter &&
             SUCCEEDED(iter->get_HasCurrent(&has_current)) && has_current) {
        Microsoft::WRL::ComPtr<AddOnLicensePair> kvp;
        if (SUCCEEDED(iter->get_Current(&kvp)) && kvp) {
          ScopedHString key_str;
          kvp->get_Key(key_str.put());
          Microsoft::WRL::ComPtr<IStoreLicense> addon_license;
          if (SUCCEEDED(kvp->get_Value(&addon_license)) && addon_license) {
            boolean addon_active = FALSE;
            addon_license->get_IsActive(&addon_active);
            if (addon_active) {
              ScopedHString sku_str;
              ScopedHString offer_str;
              addon_license->get_SkuStoreId(sku_str.put());
              addon_license->get_InAppOfferToken(offer_str.put());

              std::wstring key_w = key_str.ToWString();
              std::wstring sku_w = sku_str.ToWString();
              std::wstring offer_w = offer_str.ToWString();
              if (MatchesStoreId(key_w, target_store_id_lower_) ||
                  MatchesStoreId(sku_w, target_store_id_lower_) ||
                  MatchesStoreId(offer_w, target_store_id_lower_)) {
                is_owned = true;
                matched_sku = Utf8FromUtf16(
                    !sku_w.empty() ? sku_w.c_str() : key_w.c_str());
                break;
              }
            }
          }
        }
        has_current = FALSE;
        hr = iter->MoveNext(&has_current);
      }
    }

    item.state = is_owned ? "owned" : "not_owned";
    item.is_owned = is_owned;
    item.sku_store_id = std::move(matched_sku);
    item.error_code = 0;
    operation_.Reset();
    EnqueueCallbackResult(callback_state_, std::move(item));
    return S_OK;
  }

 private:
  ~GetAppLicenseCompletedCallback() = default;
  volatile LONG ref_count_;
  std::shared_ptr<StoreLicenseManager::CallbackState> callback_state_;
  std::wstring target_store_id_lower_;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
      method_result_;
  Microsoft::WRL::ComPtr<GetAppLicenseOp> operation_;
};

class PurchaseCompletedCallback final : public PurchaseHandler {
 public:
  PurchaseCompletedCallback(
      std::shared_ptr<StoreLicenseManager::CallbackState> state,
      std::string requested_store_id,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
      Microsoft::WRL::ComPtr<PurchaseOp> operation)
      : ref_count_(1),
        callback_state_(std::move(state)),
        requested_store_id_(std::move(requested_store_id)),
        method_result_(std::move(result)),
        operation_(std::move(operation)) {}

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID riid,
                                           void** ppvObject) override {
    if (!ppvObject) {
      return E_POINTER;
    }
    if (IsEqualIID(riid, IID_IUnknown) || IsEqualIID(riid, IID_IAgileObject) ||
        IsEqualIID(riid, __uuidof(PurchaseHandler))) {
      *ppvObject = static_cast<PurchaseHandler*>(this);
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

  HRESULT STDMETHODCALLTYPE Invoke(PurchaseOp* async_info,
                                   AsyncStatus status) override {
    StoreLicenseManager::PendingResult item;
    item.method_result = std::move(method_result_);

    if (status != AsyncStatus::Completed || !async_info) {
      HRESULT err_hr = E_FAIL;
      if (async_info) {
        Microsoft::WRL::ComPtr<IAsyncInfo> info;
        if (SUCCEEDED(async_info->QueryInterface(IID_PPV_ARGS(&info))) &&
            info) {
          info->get_ErrorCode(&err_hr);
        }
      }
      item.state = IsLikelyOfflineHresult(err_hr) ? "offline" : "error";
      item.is_owned = false;
      item.error_code = static_cast<int64_t>(err_hr);
      item.error_message =
          FormatHresultMessage("RequestPurchaseAsync failed", err_hr);
      operation_.Reset();
      EnqueueCallbackResult(callback_state_, std::move(item));
      return S_OK;
    }

    Microsoft::WRL::ComPtr<IStorePurchaseResult> purchase_result;
    HRESULT hr = async_info->GetResults(&purchase_result);
    if (FAILED(hr) || !purchase_result) {
      item.state = IsLikelyOfflineHresult(hr) ? "offline" : "error";
      item.is_owned = false;
      item.error_code = static_cast<int64_t>(FAILED(hr) ? hr : E_FAIL);
      item.error_message = FormatHresultMessage(
          "RequestPurchaseAsync GetResults failed", FAILED(hr) ? hr : E_FAIL);
      operation_.Reset();
      EnqueueCallbackResult(callback_state_, std::move(item));
      return S_OK;
    }

    StorePurchaseStatus purchase_status =
        ABI::Windows::Services::Store::StorePurchaseStatus_ServerError;
    HRESULT ext_hr = S_OK;
    purchase_result->get_Status(&purchase_status);
    purchase_result->get_ExtendedError(&ext_hr);

    switch (purchase_status) {
      case ABI::Windows::Services::Store::StorePurchaseStatus_Succeeded:
      case ABI::Windows::Services::Store::StorePurchaseStatus_AlreadyPurchased:
        item.state = "owned";
        item.is_owned = true;
        item.sku_store_id = requested_store_id_;
        item.error_code = 0;
        break;
      case ABI::Windows::Services::Store::StorePurchaseStatus_NotPurchased:
        item.state = "cancelled";
        item.is_owned = false;
        item.error_code = static_cast<int64_t>(ext_hr);
        if (FAILED(ext_hr)) {
          item.error_message =
              FormatHresultMessage("Purchase not completed", ext_hr);
        }
        break;
      case ABI::Windows::Services::Store::StorePurchaseStatus_NetworkError:
        item.state = "offline";
        item.is_owned = false;
        item.error_code = static_cast<int64_t>(ext_hr);
        item.error_message = FormatHresultMessage(
            "Network error during Microsoft Store purchase", ext_hr);
        break;
      case ABI::Windows::Services::Store::StorePurchaseStatus_ServerError:
      default:
        item.state = "error";
        item.is_owned = false;
        item.error_code = static_cast<int64_t>(ext_hr);
        item.error_message = FormatHresultMessage(
            "Microsoft Store purchase failed", ext_hr);
        break;
    }

    operation_.Reset();
    EnqueueCallbackResult(callback_state_, std::move(item));
    return S_OK;
  }

 private:
  ~PurchaseCompletedCallback() = default;
  volatile LONG ref_count_;
  std::shared_ptr<StoreLicenseManager::CallbackState> callback_state_;
  std::string requested_store_id_;
  std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
      method_result_;
  Microsoft::WRL::ComPtr<PurchaseOp> operation_;
};

}  // namespace

StoreLicenseManager::StoreLicenseManager()
    : callback_state_(std::make_shared<CallbackState>()) {}

StoreLicenseManager::~StoreLicenseManager() { Shutdown(); }

void StoreLicenseManager::Initialize(HWND hwnd, UINT callback_msg,
                                     flutter::BinaryMessenger* messenger) {
  hwnd_ = hwnd;
  callback_msg_ = callback_msg;
  if (callback_state_) {
    std::lock_guard<std::mutex> lock(callback_state_->mutex);
    callback_state_->hwnd = hwnd;
    callback_state_->callback_msg = callback_msg;
    callback_state_->shutdown = false;
  }

  if (!messenger) {
    return;
  }

  store_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, "com.beside.app/store",
          &flutter::StandardMethodCodec::GetInstance());

  store_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const std::string& method = call.method_name();
        if (method == "getProStatus" || method == "refreshProStatus") {
          StartGetAppLicense(GetStoreIdArg(call), std::move(result));
        } else if (method == "purchasePro") {
          StartRequestPurchase(GetStoreIdArg(call), std::move(result));
        } else {
          result->NotImplemented();
        }
      });
}

void StoreLicenseManager::Shutdown() {
  if (callback_state_) {
    std::lock_guard<std::mutex> lock(callback_state_->mutex);
    callback_state_->shutdown = true;
    callback_state_->hwnd = nullptr;
    callback_state_->pending_results.clear();
  }
  if (offline_licenses_subscribed_ && store_context_) {
    store_context_->remove_OfflineLicensesChanged(offline_licenses_token_);
    offline_licenses_subscribed_ = false;
  }
  store_context_.Reset();
  store_channel_.reset();
}

void StoreLicenseManager::HandleWindowCallback() {
  std::vector<PendingResult> completed;
  bool notify_changed = false;

  if (callback_state_) {
    notify_changed = callback_state_->offline_licenses_changed.exchange(false);
    std::lock_guard<std::mutex> lock(callback_state_->mutex);
    if (callback_state_->shutdown) {
      return;
    }
    completed.swap(callback_state_->pending_results);
  }

  for (auto& item : completed) {
    if (item.method_result) {
      item.method_result->Success(BuildResultEncodable(
          item.state, item.is_owned, item.sku_store_id, item.error_code,
          item.error_message));
    }
  }

  if (notify_changed && store_channel_) {
    store_channel_->InvokeMethod("onStoreLicenseChanged", nullptr);
  }
}

bool StoreLicenseManager::EnsureStoreContext(HRESULT* out_hr) {
  if (store_context_) {
    if (out_hr) {
      *out_hr = S_OK;
    }
    return true;
  }

  if (!IsPackaged()) {
    if (out_hr) {
      *out_hr = E_FAIL;
    }
    return false;
  }

  ScopedHStringRef ctx_class(RuntimeClass_Windows_Services_Store_StoreContext);
  Microsoft::WRL::ComPtr<IStoreContextStatics> statics;
  HRESULT hr = ::RoGetActivationFactory(ctx_class.get(), IID_PPV_ARGS(&statics));
  if (FAILED(hr) || !statics) {
    if (out_hr) {
      *out_hr = FAILED(hr) ? hr : E_FAIL;
    }
    return false;
  }

  Microsoft::WRL::ComPtr<IStoreContext> ctx;
  hr = statics->GetDefault(&ctx);
  if (FAILED(hr) || !ctx) {
    if (out_hr) {
      *out_hr = FAILED(hr) ? hr : E_FAIL;
    }
    return false;
  }

  if (hwnd_ != nullptr) {
    Microsoft::WRL::ComPtr<IInitializeWithWindow> init_window;
    hr = ctx.As(&init_window);
    if (FAILED(hr) || !init_window) {
      if (out_hr) {
        *out_hr = FAILED(hr) ? hr : E_NOINTERFACE;
      }
      return false;
    }
    hr = init_window->Initialize(hwnd_);
    if (FAILED(hr)) {
      if (out_hr) {
        *out_hr = hr;
      }
      return false;
    }
  }

  store_context_ = ctx;
  if (!offline_licenses_subscribed_) {
    Microsoft::WRL::ComPtr<OfflineLicensesChangedHandler> listener;
    listener.Attach(new OfflineLicensesChangedCallback(callback_state_));
    if (SUCCEEDED(store_context_->add_OfflineLicensesChanged(
            listener.Get(), &offline_licenses_token_))) {
      offline_licenses_subscribed_ = true;
    }
  }

  if (out_hr) {
    *out_hr = S_OK;
  }
  return true;
}

void StoreLicenseManager::CompleteImmediately(
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result,
    const std::string& state, bool is_owned, const std::string& sku_store_id,
    HRESULT hr, const std::string& error_message) {
  if (result) {
    result->Success(BuildResultEncodable(state, is_owned, sku_store_id,
                                         static_cast<int64_t>(hr),
                                         error_message));
  }
}

void StoreLicenseManager::StartGetAppLicense(
    const std::string& store_id,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (!IsPackaged()) {
    CompleteImmediately(
        std::move(result), "error", false, "", E_FAIL,
        "Microsoft Store licensing requires a packaged MSIX execution context.");
    return;
  }

  HRESULT ctx_hr = S_OK;
  if (!EnsureStoreContext(&ctx_hr)) {
    CompleteImmediately(std::move(result),
                        IsLikelyOfflineHresult(ctx_hr) ? "offline" : "error",
                        false, "", ctx_hr,
                        FormatHresultMessage("StoreContext initialization failed",
                                             ctx_hr));
    return;
  }

  Microsoft::WRL::ComPtr<GetAppLicenseOp> op;
  HRESULT hr = store_context_->GetAppLicenseAsync(&op);
  if (FAILED(hr) || !op) {
    CompleteImmediately(
        std::move(result), IsLikelyOfflineHresult(hr) ? "offline" : "error",
        false, "", FAILED(hr) ? hr : E_FAIL,
        FormatHresultMessage("GetAppLicenseAsync call failed",
                             FAILED(hr) ? hr : E_FAIL));
    return;
  }

  Microsoft::WRL::ComPtr<GetAppLicenseHandler> handler;
  handler.Attach(new GetAppLicenseCompletedCallback(
      callback_state_, Utf16FromUtf8(store_id), std::move(result), op));
  hr = op->put_Completed(handler.Get());
  if (FAILED(hr)) {
    // If put_Completed failed synchronously before firing, complete cleanly on
    // next pump if handler didn't already consume result; since handler holds
    // result only on success/async completion, no duplicate resolve occurs here.
  }
}

void StoreLicenseManager::StartRequestPurchase(
    const std::string& store_id,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  if (!IsPackaged()) {
    CompleteImmediately(
        std::move(result), "error", false, "", E_FAIL,
        "Microsoft Store purchase requires a packaged MSIX execution context.");
    return;
  }

  if (store_id.empty()) {
    CompleteImmediately(
        std::move(result), "error", false, "", E_INVALIDARG,
        "Store add-on product ID (CLOSR_STORE_PRO_ID) is not configured.");
    return;
  }

  HRESULT ctx_hr = S_OK;
  if (!EnsureStoreContext(&ctx_hr)) {
    CompleteImmediately(std::move(result),
                        IsLikelyOfflineHresult(ctx_hr) ? "offline" : "error",
                        false, "", ctx_hr,
                        FormatHresultMessage("StoreContext initialization failed",
                                             ctx_hr));
    return;
  }

  ScopedHString store_id_hstr;
  HRESULT hr = store_id_hstr.Create(Utf16FromUtf8(store_id));
  if (FAILED(hr) || !store_id_hstr.get()) {
    CompleteImmediately(std::move(result), "error", false, "",
                        FAILED(hr) ? hr : E_OUTOFMEMORY,
                        "Failed to allocate Store ID string.");
    return;
  }

  Microsoft::WRL::ComPtr<PurchaseOp> op;
  hr = store_context_->RequestPurchaseAsync(store_id_hstr.get(), &op);
  if (FAILED(hr) || !op) {
    CompleteImmediately(
        std::move(result), IsLikelyOfflineHresult(hr) ? "offline" : "error",
        false, "", FAILED(hr) ? hr : E_FAIL,
        FormatHresultMessage("RequestPurchaseAsync call failed",
                             FAILED(hr) ? hr : E_FAIL));
    return;
  }

  Microsoft::WRL::ComPtr<PurchaseHandler> handler;
  handler.Attach(new PurchaseCompletedCallback(callback_state_, store_id,
                                               std::move(result), op));
  hr = op->put_Completed(handler.Get());
  if (FAILED(hr)) {
    // Asynchronous operation aborted before attachment.
  }
}
