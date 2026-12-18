import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../constants.dart';

/// Entitlement states reported by the Windows Store Add-On channel.
enum StoreEntitlementState {
  unknown,
  checking,
  owned,
  notOwned,
  offline,
  cancelled,
  error,
}

/// Result returned by `com.beside.app/store` license and purchase calls.
class StoreLicenseResult {
  final StoreEntitlementState state;
  final bool isOwned;
  final String skuStoreId;
  final int errorCode;
  final String errorMessage;

  const StoreLicenseResult({
    required this.state,
    required this.isOwned,
    this.skuStoreId = '',
    this.errorCode = 0,
    this.errorMessage = '',
  });

  bool get isTransientFailure =>
      state == StoreEntitlementState.offline ||
      state == StoreEntitlementState.error;

  factory StoreLicenseResult.fromMap(Map<Object?, Object?>? map) {
    if (map == null) {
      return const StoreLicenseResult(
        state: StoreEntitlementState.error,
        isOwned: false,
        errorMessage: 'Empty response from Microsoft Store bridge.',
      );
    }
    final rawState = (map['state'] as String? ?? 'error').trim().toLowerCase();
    final isOwned = map['isOwned'] == true;
    final skuStoreId = (map['skuStoreId'] as String? ?? '').trim();
    final rawCode = map['errorCode'];
    final errorCode = rawCode is int ? rawCode : 0;
    final errorMessage = (map['errorMessage'] as String? ?? '').trim();

    final parsedState = switch (rawState) {
      'owned' => StoreEntitlementState.owned,
      'not_owned' => StoreEntitlementState.notOwned,
      'offline' => StoreEntitlementState.offline,
      'cancelled' => StoreEntitlementState.cancelled,
      _ => StoreEntitlementState.error,
    };

    return StoreLicenseResult(
      state: parsedState,
      isOwned: isOwned && parsedState == StoreEntitlementState.owned,
      skuStoreId: skuStoreId,
      errorCode: errorCode,
      errorMessage: errorMessage,
    );
  }
}

/// Bridge to the native Windows `StoreLicenseManager` over `com.beside.app/store`.
class StoreLicenseService {
  static const MethodChannel _channel = MethodChannel('com.beside.app/store');

  /// Optional test hook intercepting all `com.beside.app/store` calls.
  @visibleForTesting
  static Future<Map<Object?, Object?>?> Function(
    String method,
    Map<String, Object?> args,
  )?
  debugMockHandler;

  /// Optional test override for `BESIDE_STORE_SIMULATE` (`free` or `pro`).
  @visibleForTesting
  static String? debugSimulateOverride;

  static VoidCallback? _licenseChangedListener;
  static bool _handlerRegistered = false;

  /// Resolves simulation mode from inputs; debug overrides and env vars are
  /// honored only when [isDebugMode] is true (ignored in release/upload builds).
  @visibleForTesting
  static String resolveEffectiveSimulateMode({
    required bool isDebugMode,
    String compileDefine = BesideConstants.storeSimulateMode,
    String? testOverride,
    Map<String, String>? environment,
  }) {
    if (isDebugMode) {
      final cleanedTestOverride = (testOverride ?? '').trim().toLowerCase();
      if (cleanedTestOverride == 'free' || cleanedTestOverride == 'pro') {
        return cleanedTestOverride;
      }
    }
    final cleanedCompile = compileDefine.trim().toLowerCase();
    if (cleanedCompile == 'free' || cleanedCompile == 'pro') {
      return cleanedCompile;
    }
    if (isDebugMode && environment != null) {
      final envOverride =
          (environment['CLOSR_STORE_SIMULATE'] ?? '').trim().toLowerCase();
      if (envOverride == 'free' || envOverride == 'pro') {
        return envOverride;
      }
    }
    return '';
  }

  /// Resolves active Store simulation mode (`'free'`, `'pro'`, or `''`).
  ///
  /// Uses compile-time `CLOSR_STORE_SIMULATE` (stripped/omitted on upload builds)
  /// or, in debug mode only, `debugSimulateOverride` and the `CLOSR_STORE_SIMULATE`
  /// environment variable (compiled out in `--release` builds).
  static String get effectiveSimulateMode {
    if (kDebugMode) {
      Map<String, String>? env;
      try {
        env = Platform.environment;
      } catch (_) {
        // Platform.environment may be unsupported on mock targets; ignore.
      }
      return resolveEffectiveSimulateMode(
        isDebugMode: true,
        compileDefine: BesideConstants.storeSimulateMode,
        testOverride: debugSimulateOverride,
        environment: env,
      );
    }
    return resolveEffectiveSimulateMode(
      isDebugMode: false,
      compileDefine: BesideConstants.storeSimulateMode,
    );
  }

  /// Registers a callback invoked when the Windows Store emits
  /// `OfflineLicensesChanged` over the method channel.
  static void setLicenseChangedListener(VoidCallback? onChanged) {
    _licenseChangedListener = onChanged;
    if (onChanged == null) {
      if (_handlerRegistered) {
        _channel.setMethodCallHandler(null);
        _handlerRegistered = false;
      }
      return;
    }
    if (!_handlerRegistered) {
      _handlerRegistered = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'onStoreLicenseChanged') {
          _licenseChangedListener?.call();
        }
        return null;
      });
    }
  }

  static Future<StoreLicenseResult> getProStatus({String? storeId}) {
    return _invokeStoreMethod('getProStatus', storeId: storeId);
  }

  static Future<StoreLicenseResult> refreshProStatus({String? storeId}) {
    return _invokeStoreMethod('refreshProStatus', storeId: storeId);
  }

  static Future<StoreLicenseResult> purchasePro({String? storeId}) {
    return _invokeStoreMethod('purchasePro', storeId: storeId);
  }

  static Future<StoreLicenseResult> _invokeStoreMethod(
    String method, {
    String? storeId,
  }) async {
    final effectiveId = (storeId ?? BesideConstants.storeProProductId).trim();
    final args = <String, Object?>{'storeId': effectiveId};

    final mock = debugMockHandler;
    if (mock != null) {
      try {
        final result = await mock(method, args);
        return StoreLicenseResult.fromMap(result);
      } catch (e) {
        return StoreLicenseResult(
          state: StoreEntitlementState.error,
          isOwned: false,
          errorMessage: e.toString(),
        );
      }
    }

    if (kDebugMode || BesideConstants.isStoreSimulateEnabled) {
      final simMode = effectiveSimulateMode;
      if (simMode == 'pro') {
        return StoreLicenseResult(
          state: StoreEntitlementState.owned,
          isOwned: true,
          skuStoreId: effectiveId.isNotEmpty ? effectiveId : 'simulated-pro',
        );
      }
      if (simMode == 'free') {
        if (method == 'purchasePro') {
          return const StoreLicenseResult(
            state: StoreEntitlementState.cancelled,
            isOwned: false,
            errorMessage:
                'Simulated Free mode active (BESIDE_STORE_SIMULATE=free). Set BESIDE_STORE_SIMULATE=pro to simulate Pro.',
          );
        }
        return const StoreLicenseResult(
          state: StoreEntitlementState.notOwned,
          isOwned: false,
        );
      }
    }

    if (!Platform.isWindows) {
      return const StoreLicenseResult(
        state: StoreEntitlementState.error,
        isOwned: false,
        errorMessage: 'Microsoft Store licensing is only supported on Windows.',
      );
    }

    try {
      final raw = await _channel.invokeMapMethod<Object?, Object?>(method, args);
      return StoreLicenseResult.fromMap(raw);
    } on MissingPluginException {
      return const StoreLicenseResult(
        state: StoreEntitlementState.error,
        isOwned: false,
        errorMessage: 'Microsoft Store bridge is unavailable.',
      );
    } catch (e) {
      return StoreLicenseResult(
        state: StoreEntitlementState.error,
        isOwned: false,
        errorMessage: e.toString(),
      );
    }
  }
}
