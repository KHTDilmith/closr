import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter/services.dart';
import 'src/rust/frb_generated.dart';
import 'theme/beside_theme.dart';
import 'state/beside_state.dart';
import 'screens/call_screen.dart';
import 'screens/home_screen.dart';
import 'services/call_controller.dart';
import 'screens/onboarding_screen.dart';
import 'screens/splash_screen.dart';

Future<void> main([List<String> args = const []]) async {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: BesideColors.canvas,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );
  // Initialize flutter_rust_bridge runtime
  try {
    if (Platform.isWindows) {
      final exeDir = File(Platform.resolvedExecutable).parent.path;
      final dllPath = '$exeDir\\rust_bridge.dll';
      if (File(dllPath).existsSync()) {
        await RustLib.init(externalLibrary: ExternalLibrary.open(dllPath));
      } else {
        await RustLib.init();
      }
    } else {
      await RustLib.init();
    }
  } catch (e, stack) {
    debugPrint('RustLib.init warning: $e\n$stack');
  }
  final startMinimized = args.contains('--minimized');
  final hasQuickSendArgs = args.any((a) => !a.startsWith('-'));
  runApp(BesideApp(showSplash: !startMinimized && !hasQuickSendArgs));
}

class BesideApp extends StatefulWidget {
  final bool showSplash;

  const BesideApp({
    super.key,
    this.showSplash = true,
  });

  @override
  State<BesideApp> createState() => _BesideAppState();
}

class _BesideAppState extends State<BesideApp> with WidgetsBindingObserver {
  final BesideState _state = BesideState();
  late bool _isSplashDone;

  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  bool _incomingCallScreenOpen = false;

  @override
  void initState() {
    super.initState();
    _isSplashDone = !widget.showSplash;
    WidgetsBinding.instance.addObserver(this);
    _state.callController.addListener(_onCallStateChanged);
    _state.initialize();
  }

  void _onCallStateChanged() {
    final phase = _state.callController.phase;
    if (phase == CallPhase.ringingIncoming && !_incomingCallScreenOpen) {
      _incomingCallScreenOpen = true;
      _navigatorKey.currentState
          ?.push(
            MaterialPageRoute(
              builder: (_) => CallScreen(controller: _state.callController),
            ),
          )
          .whenComplete(() => _incomingCallScreenOpen = false);
    }
  }

  @override
  void dispose() {
    _state.callController.removeListener(_onCallStateChanged);
    WidgetsBinding.instance.removeObserver(this);
    _state.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Do NOT treat AppLifecycleState.inactive as backgrounded — opening the file picker,
    // permission dialogs, or pulling down the notification shade triggers `inactive` and
    // must not tear down LAN discovery or Wi-Fi locks.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _state.onAppBackgrounded();
    } else if (state == AppLifecycleState.resumed) {
      _state.onAppForegrounded();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _state,
      builder: (context, _) {
        final platformBrightness = MediaQuery.maybePlatformBrightnessOf(context) ??
            WidgetsBinding.instance.platformDispatcher.platformBrightness;
        final isDark = _state.themeMode == ThemeMode.dark ||
            (_state.themeMode == ThemeMode.system &&
                platformBrightness == Brightness.dark);
        BesideColors.isDark = isDark;

        return MaterialApp(
          navigatorKey: _navigatorKey,
          title: 'Closr',
          debugShowCheckedModeBanner: false,
          theme: BesideTheme.lightTheme,
          darkTheme: BesideTheme.darkTheme,
          themeMode: _state.themeMode,
          home: AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: !_isSplashDone
                ? SplashScreen(
                    key: const ValueKey('splash'),
                    state: _state,
                    onLoaded: () {
                      if (mounted) {
                        setState(() {
                          _isSplashDone = true;
                        });
                      }
                    },
                  )
                : (!_state.hasCompletedSetup && widget.showSplash
                    ? OnboardingScreen(
                        key: const ValueKey('onboarding'),
                        state: _state,
                        onComplete: () {
                          if (mounted) {
                            setState(() {});
                          }
                        },
                      )
                    : HomeScreen(key: const ValueKey('home'), state: _state)),
          ),
        );
      },
    );
  }
}
