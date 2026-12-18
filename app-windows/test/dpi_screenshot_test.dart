import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/theme/beside_theme.dart';

Directory _resolveArtifactDir() {
  final envDir = Platform.environment['ARTIFACT_DIR'];
  if (envDir != null && envDir.trim().isNotEmpty) {
    final d = Directory(envDir.trim());
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }
  const defaultPath = r'C:\Users\KHThi\.gemini\antigravity-cli\brain\ad195a36-af5f-4419-bbc7-5b370fb27930';
  try {
    final d = Directory(defaultPath);
    if (d.existsSync()) return d;
    d.createSync(recursive: true);
    return d;
  } catch (_) {
    final fallback = Directory('${Directory.systemTemp.path}${Platform.pathSeparator}beside_dpi_screenshots');
    if (!fallback.existsSync()) fallback.createSync(recursive: true);
    return fallback;
  }
}

void main() {
  final artifactDir = _resolveArtifactDir();

  testWidgets('Capture DPI screenshots at 100%, 125%, and 150%', (tester) async {
    for (final scale in [
      {'name': 'dpi_100', 'ratio': 1.0},
      {'name': 'dpi_125', 'ratio': 1.25},
      {'name': 'dpi_150', 'ratio': 1.50},
    ]) {
      final ratio = scale['ratio'] as double;
      final name = scale['name'] as String;

      tester.view.devicePixelRatio = ratio;
      tester.view.physicalSize = Size(1100 * ratio, 750 * ratio);

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const rust_api.AppDeviceInfo(
          deviceName: 'Windows Workstation',
          fingerprint: '3b89f81a70c8d19e64e5c82490b4d4452a356073f1d82f7c00192a543666b6c1',
        ),
      );
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );
      state.setIsDiscoveringForTesting(true);

      final boundaryKey = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          theme: BesideTheme.darkTheme,
          debugShowCheckedModeBanner: false,
          home: RepaintBoundary(
            key: boundaryKey,
            child: Scaffold(
              body: HomeScreen(state: state),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));

      final boundary = boundaryKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      expect(boundary, isNotNull);

      await tester.runAsync(() async {
        final image = await boundary!.toImage(pixelRatio: ratio);
        final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
        if (byteData != null) {
          final outPath = '${artifactDir.path}${Platform.pathSeparator}$name.png';
          final file = File(outPath);
          if (!file.parent.existsSync()) {
            file.parent.createSync(recursive: true);
          }
          file.writeAsBytesSync(byteData.buffer.asUint8List());
          debugPrint('Wrote $outPath (${byteData.lengthInBytes} bytes)');
        }
      });

      // Tear down widget tree cleanly to dispose animation controllers before next iteration
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }
  });
}
