import 'dart:ffi';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

/// Receives OS network change notifications and reports them as the same coarse events the
/// Android layer uses: `available`, `lost`, `linkPropertiesChanged`.
///
/// Windows has no `ConnectivityManager`. Without this, the only way the app learns that
/// Wi-Fi came up is a polling timer, which is slow while the window is unfocused. Here the
/// OS tells us immediately (IP Helper `NotifyUnicastIpAddressChange` and
/// `NotifyIpInterfaceChange`), so no polling loop is needed to start/restore discovery.
///
/// The callback only carries a coarse event name; the consumer re-reads the real interface
/// state (the Rust core) before acting, so a spurious event is harmless.
abstract class NetworkChangeMonitor {
  /// Starts delivering events to [onChange]. Idempotent.
  void start(void Function(String event) onChange);

  /// Stops delivering events and releases every OS resource. Idempotent.
  void stop();

  bool get isRunning;
}

/// No-op monitor for platforms (and tests) without OS notifications.
class NoopNetworkChangeMonitor implements NetworkChangeMonitor {
  @override
  bool isRunning = false;

  @override
  void start(void Function(String event) onChange) => isRunning = true;

  @override
  void stop() => isRunning = false;
}

// IP Helper constants.
const int _afInet = 2; // IPv4: Beside binds a site-local IPv4 address.
const int _mibParameterNotification = 0;
const int _mibAddInstance = 1;
const int _mibDeleteInstance = 2;
const int _lptr = 0x0040; // LMEM_FIXED | LMEM_ZEROINIT

typedef _NotifyNative = Uint32 Function(
  Uint16 family,
  Pointer<NativeFunction<_ChangeCallbackNative>> callback,
  Pointer<Void> context,
  Uint8 initialNotification,
  Pointer<IntPtr> handle,
);
typedef _NotifyDart = int Function(
  int family,
  Pointer<NativeFunction<_ChangeCallbackNative>> callback,
  Pointer<Void> context,
  int initialNotification,
  Pointer<IntPtr> handle,
);
typedef _ChangeCallbackNative = Void Function(
  Pointer<Void> context,
  Pointer<Void> row,
  Int32 notificationType,
);
typedef _CancelNative = Uint32 Function(IntPtr handle);
typedef _CancelDart = int Function(int handle);
typedef _LocalAllocNative = Pointer<Void> Function(Uint32 flags, IntPtr bytes);
typedef _LocalAllocDart = Pointer<Void> Function(int flags, int bytes);
typedef _LocalFreeNative = Pointer<Void> Function(Pointer<Void> mem);
typedef _LocalFreeDart = Pointer<Void> Function(Pointer<Void> mem);

/// Windows implementation backed by IP Helper change notifications.
///
/// Callbacks arrive on an OS thread-pool thread; [NativeCallable.listener] marshals them
/// onto this isolate's event loop, so no Dart state is touched from a foreign thread.
class WindowsNetworkChangeMonitor implements NetworkChangeMonitor {
  NativeCallable<_ChangeCallbackNative>? _addressCallable;
  NativeCallable<_ChangeCallbackNative>? _interfaceCallable;
  int _addressHandle = 0;
  int _interfaceHandle = 0;
  void Function(String event)? _onChange;

  DynamicLibrary? _iphlpapi;
  DynamicLibrary? _kernel32;

  @override
  bool get isRunning => _onChange != null;

  @override
  void start(void Function(String event) onChange) {
    if (isRunning || kIsWeb || !Platform.isWindows) return;
    _onChange = onChange;
    try {
      _iphlpapi ??= DynamicLibrary.open('iphlpapi.dll');
      _kernel32 ??= DynamicLibrary.open('kernel32.dll');

      _addressCallable =
          NativeCallable<_ChangeCallbackNative>.listener(_onNativeEvent);
      _addressHandle = _register('NotifyUnicastIpAddressChange', _addressCallable!);

      _interfaceCallable =
          NativeCallable<_ChangeCallbackNative>.listener(_onNativeEvent);
      _interfaceHandle = _register('NotifyIpInterfaceChange', _interfaceCallable!);

      if (_addressHandle == 0 && _interfaceHandle == 0) {
        debugPrint('[NetworkChangeMonitor] registration failed; no OS notifications');
        stop();
      }
    } catch (e) {
      debugPrint('[NetworkChangeMonitor] unavailable: $e');
      stop();
    }
  }

  /// Registers one IP Helper notification; returns its handle or 0 on failure.
  int _register(
    String functionName,
    NativeCallable<_ChangeCallbackNative> callable,
  ) {
    final notify = _iphlpapi!.lookupFunction<_NotifyNative, _NotifyDart>(functionName);
    final localAlloc =
        _kernel32!.lookupFunction<_LocalAllocNative, _LocalAllocDart>('LocalAlloc');
    final localFree =
        _kernel32!.lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');

    final slot = localAlloc(_lptr, sizeOf<IntPtr>()).cast<IntPtr>();
    if (slot == nullptr) return 0;
    try {
      final rc = notify(_afInet, callable.nativeFunction, nullptr, 0, slot);
      if (rc != 0) {
        debugPrint('[NetworkChangeMonitor] $functionName failed: $rc');
        return 0;
      }
      return slot.value;
    } finally {
      localFree(slot.cast<Void>());
    }
  }

  void _onNativeEvent(Pointer<Void> context, Pointer<Void> row, int type) {
    final cb = _onChange;
    if (cb == null) return;
    switch (type) {
      case _mibAddInstance:
        cb('available');
      case _mibDeleteInstance:
        cb('lost');
      case _mibParameterNotification:
        cb('linkPropertiesChanged');
      default:
        break; // initial-notification marker etc.
    }
  }

  @override
  void stop() {
    _onChange = null;
    final iphlpapi = _iphlpapi;
    if (iphlpapi != null) {
      final cancel =
          iphlpapi.lookupFunction<_CancelNative, _CancelDart>('CancelMibChangeNotify2');
      // Cancelling first guarantees no further native callbacks before the callables close.
      if (_addressHandle != 0) cancel(_addressHandle);
      if (_interfaceHandle != 0) cancel(_interfaceHandle);
    }
    _addressHandle = 0;
    _interfaceHandle = 0;
    _addressCallable?.close();
    _interfaceCallable?.close();
    _addressCallable = null;
    _interfaceCallable = null;
  }
}

/// Default monitor for the current platform.
NetworkChangeMonitor createPlatformNetworkChangeMonitor() {
  if (!kIsWeb && Platform.isWindows) return WindowsNetworkChangeMonitor();
  return NoopNetworkChangeMonitor();
}
