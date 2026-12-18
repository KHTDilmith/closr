// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:app_android/src/rust/frb_generated.dart';
import 'package:app_android/src/rust/api/self_test.dart';
import 'package:app_android/src/rust/api/app_api.dart' as rust_api;

void main() {
  test('Native bridge loads rust_bridge.dll and executes self-test & API on Windows', () async {
    // Locate rust_bridge.dll in build output or target directory
    final candidatePaths = [
      'build/windows/x64/runner/Debug/rust_bridge.dll',
      '../target/debug/rust_bridge.dll',
      '../target/release/rust_bridge.dll',
    ];
    String? dllPath;
    for (final p in candidatePaths) {
      if (File(p).existsSync()) {
        dllPath = File(p).absolute.path;
        break;
      }
    }

    if (dllPath == null) {
      print('SKIPPED: rust_bridge.dll is absent (compile with `cargo build -p rust_bridge` first)');
      return;
    }

    await RustLib.init(
      externalLibrary: ExternalLibrary.open(dllPath),
    );

    // Call Rust device identity API
    final tempDir = Directory.systemTemp.createTempSync('beside_smoke_test');
    try {
      // Call Rust self-test
      final selfTest = await runCoreSelfTest(workDir: tempDir.path);
      print('Core self-test result: overallPassed=${selfTest.overallPassed}, tlsVersion=${selfTest.tlsVersion}, speed=${selfTest.benchmarkSpeedMbps} Mbps');
      expect(selfTest.overallPassed, isTrue);

      final devInfo = await rust_api.initDeviceIdentity(
        configDir: tempDir.path,
        deviceName: 'WindowsSmokePeer',
      );
      print('Initialized device info: name=${devInfo.deviceName}, fp=${devInfo.fingerprint}');
      expect(devInfo.deviceName, equals('WindowsSmokePeer'));
      expect(devInfo.fingerprint, isNotEmpty);
    } finally {
      tempDir.deleteSync(recursive: true);
    }
  });
}
