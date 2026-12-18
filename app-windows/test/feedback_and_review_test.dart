import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/state/beside_state.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/settings_sheet.dart';
import 'package:app_windows/models/history_item.dart';
import 'package:app_windows/src/rust/api/app_api.dart' as rust_api;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late BesideState state;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('beside_feedback_test_');
    state = BesideState();
    state.setPathsForTesting(
      configDir: tempDir.path,
      saveDirectory: tempDir.path,
    );
    state.setDeviceInfoForTesting(
      const rust_api.AppDeviceInfo(
        deviceName: 'Host PC',
        fingerprint: '1234567890abcdef1234567890abcdef1234567890abcdef1234567890abcdef',
      ),
    );
  });

  tearDown(() async {
    try {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    } catch (_) {}
  });

  group('Feedback State & Eligibility Tests', () {
    test('Default feedback state is inactive until 5 successful transfers', () {
      expect(state.successfulTransfersCount, 0);
      expect(state.feedbackDismissed, isFalse);
      expect(state.feedbackSubmitted, isFalse);
      expect(state.feedbackPromptEligible, isFalse);

      state.setFeedbackStateForTesting(transfersCount: 4);
      expect(state.feedbackPromptEligible, isFalse);

      state.setFeedbackStateForTesting(transfersCount: 5);
      expect(state.feedbackPromptEligible, isTrue);
    });

    test('Dismissing feedback permanently suppresses eligibility', () async {
      state.setFeedbackStateForTesting(transfersCount: 6);
      expect(state.feedbackPromptEligible, isTrue);

      await state.dismissFeedback();
      expect(state.feedbackDismissed, isTrue);
      expect(state.feedbackPromptEligible, isFalse);
    });

    test('addHistoryItem increments successful transfers count', () async {
      expect(state.successfulTransfersCount, 0);

      await state.addHistoryItem(
        BesideHistoryItem(
          id: 'item-1',
          type: HistoryType.file,
          isOutgoing: false,
          peerName: 'Pixel 9',
          peerFingerprint: 'abcd1234',
          title: 'photo.jpg',
          totalBytes: 1024,
          timestamp: DateTime.now(),
        ),
      );

      expect(state.successfulTransfersCount, 1);
    });

    test('Settings file saves and restores feedback tracking correctly', () async {
      state.setFeedbackStateForTesting(
        transfersCount: 7,
        dismissed: true,
        submitted: false,
      );

      // Verify written data
      final settingsFile = File('${tempDir.path}/settings.json');
      await state.dismissFeedback();
      expect(settingsFile.existsSync(), isTrue);

      final decoded = jsonDecode(await settingsFile.readAsString()) as Map<String, dynamic>;
      expect(decoded['successfulTransfersCount'], 7);
      expect(decoded['feedbackDismissed'], isTrue);
      expect(decoded['feedbackSubmitted'], isFalse);
    });
  });

  group('HomeScreen Feedback Card Widget Tests', () {
    testWidgets('Ambient feedback card is hidden when not eligible', (tester) async {
      state.setFeedbackStateForTesting(transfersCount: 2);

      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeScreen(state: state),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('feedback_prompt_card')), findsNothing);
    });

    testWidgets('Ambient feedback card appears when eligible and allows 5-star rating flow', (tester) async {
      state.setFeedbackStateForTesting(transfersCount: 5);

      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeScreen(state: state),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('feedback_prompt_card')), findsOneWidget);
      expect(find.text('Enjoying Closr?'), findsOneWidget);

      // Rate 5 stars
      await tester.tap(find.byKey(const Key('feedback_star_5')));
      await tester.pump();

      expect(find.byKey(const Key('feedback_sourceforge_button')), findsOneWidget);
      expect(find.byKey(const Key('feedback_website_button')), findsOneWidget);

      // Dismiss button dismisses the card
      await tester.tap(find.byKey(const Key('dismiss_feedback_prompt_button')));
      await tester.pump();

      expect(state.feedbackDismissed, isTrue);
      expect(find.byKey(const Key('feedback_prompt_card')), findsNothing);
    });

    testWidgets('Rating 2 stars reveals constructive feedback comment input', (tester) async {
      state.setFeedbackStateForTesting(transfersCount: 8);

      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HomeScreen(state: state),
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const Key('feedback_prompt_card')), findsOneWidget);

      // Tap 2 stars
      await tester.tap(find.byKey(const Key('feedback_star_2')));
      await tester.pump();

      expect(find.byKey(const Key('feedback_comment_input')), findsOneWidget);
      expect(find.byKey(const Key('feedback_submit_comment_button')), findsOneWidget);
    });
  });

  group('SettingsSheet Feedback & Review Card Tests', () {
    testWidgets('About tab displays User Reviews & Feedback section and opens feedback dialog', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SettingsSheet(state: state),
          ),
        ),
      );
      await tester.pump();

      // Switch to About Tab (tab index 3)
      final aboutTab = find.text('About & Support');
      expect(aboutTab, findsOneWidget);
      await tester.tap(aboutTab);
      await tester.pumpAndSettle();

      expect(find.text('USER REVIEWS & FEEDBACK'), findsOneWidget);
      expect(find.byKey(const Key('settings_write_review_button')), findsOneWidget);
      expect(find.byKey(const Key('settings_send_feedback_button')), findsOneWidget);

      // Open Feedback Dialog
      await tester.ensureVisible(find.byKey(const Key('settings_send_feedback_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('settings_send_feedback_button')));
      await tester.pumpAndSettle();

      expect(find.text('Send Feedback'), findsNWidgets(2));
      expect(find.byKey(const Key('dialog_star_5')), findsOneWidget);
      expect(find.byKey(const Key('dialog_feedback_text_field')), findsOneWidget);
      expect(find.byKey(const Key('dialog_feedback_submit_button')), findsOneWidget);

      // Cancel Dialog
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
    });
  });
}
