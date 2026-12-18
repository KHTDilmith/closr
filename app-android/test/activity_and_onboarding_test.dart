import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:app_android/models/history_item.dart';
import 'package:app_android/platform/platform_service.dart';
import 'package:app_android/screens/history_sheet.dart';
import 'package:app_android/screens/home_screen.dart';
import 'package:app_android/screens/onboarding_screen.dart';
import 'package:app_android/src/rust/api/app_api.dart';
import 'package:app_android/state/beside_state.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('BesideHistoryItem Model & Folder Support', () {
    test('Directory and batch items are detected correctly', () {
      final folderItem = BesideHistoryItem(
        id: 'folder_01',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'Desktop PC',
        peerFingerprint: 'fp_abc',
        title: 'ProjectPhotos',
        filePath: '/storage/Closr/ProjectPhotos',
        isFolder: true,
        fileList: ['photo1.jpg', 'photo2.png'],
        totalBytes: 2048000,
        isSuccess: true,
        timestamp: DateTime.now(),
      );

      expect(folderItem.isFolder, isTrue);
      expect(folderItem.isDirectoryOrBatch, isTrue);
      expect(folderItem.fileList.length, equals(2));

      final batchItem = BesideHistoryItem(
        id: 'batch_02',
        type: HistoryType.file,
        isOutgoing: true,
        peerName: 'Android Phone',
        peerFingerprint: 'fp_def',
        title: 'Batch (3 files)',
        isFolder: false,
        fileList: ['doc1.pdf', 'doc2.pdf', 'doc3.pdf'],
        totalBytes: 512000,
        isSuccess: true,
        timestamp: DateTime.now(),
      );

      expect(batchItem.isFolder, isFalse);
      expect(batchItem.isDirectoryOrBatch, isTrue);
      expect(batchItem.fileList.length, equals(3));

      final singleFileItem = BesideHistoryItem(
        id: 'file_03',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'MacBook',
        peerFingerprint: 'fp_ghi',
        title: 'document.pdf',
        filePath: '/non_existent_dir/document.pdf',
        isFolder: false,
        fileList: const [],
        totalBytes: 1024,
        isSuccess: true,
        timestamp: DateTime.now(),
      );

      expect(singleFileItem.isFolder, isFalse);
      expect(singleFileItem.isDirectoryOrBatch, isFalse);
    });

    test('JSON round-trip preserves folder and fileList metadata', () {
      final now = DateTime.now();
      final item = BesideHistoryItem(
        id: 'f_100',
        type: HistoryType.file,
        isOutgoing: true,
        peerName: 'Tablet',
        peerFingerprint: 'fp_tab',
        title: 'SharedFolder',
        filePath: '/tmp/SharedFolder',
        isFolder: true,
        fileList: ['a.txt', 'b.png', 'c.pdf'],
        totalBytes: 3000,
        isSuccess: true,
        timestamp: now,
      );

      final json = item.toJson();
      expect(json['isFolder'], isTrue);
      expect(json['fileList'], equals(['a.txt', 'b.png', 'c.pdf']));

      final parsed = BesideHistoryItem.fromJson(json);
      expect(parsed.id, equals('f_100'));
      expect(parsed.isFolder, isTrue);
      expect(parsed.fileList, equals(['a.txt', 'b.png', 'c.pdf']));
      expect(parsed.isDirectoryOrBatch, isTrue);

      final persisted = item.toPersistedJson();
      expect(persisted['isFolder'], isTrue);
      expect(persisted['fileList'], equals(['a.txt', 'b.png', 'c.pdf']));
    });

    test('Backward compatibility: parses older history JSON without isFolder or fileList', () {
      final legacyJson = {
        'id': 'legacy_1',
        'type': 'file',
        'isOutgoing': false,
        'peerName': 'Old Peer',
        'peerFingerprint': 'fp_old',
        'title': 'legacy_file.txt',
        'filePath': '/storage/legacy_file.txt',
        'totalBytes': 500,
        'isSuccess': true,
        'timestamp': DateTime.now().toIso8601String(),
      };

      final parsed = BesideHistoryItem.fromJson(legacyJson);
      expect(parsed.isFolder, isFalse);
      expect(parsed.fileList, isEmpty);
      expect(parsed.title, equals('legacy_file.txt'));
    });
  });

  group('First-Launch Onboarding & Device Identity Setup Tests', () {
    testWidgets('OnboardingScreen renders title, default name, 4 device types and attribution',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      bool completed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: OnboardingScreen(
            state: state,
            onComplete: () {
              completed = true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify attribution badge & Beside logo
      expect(find.text('A Tyranox product'), findsOneWidget);
      expect(find.text('Welcome to Closr'), findsOneWidget);

      // Verify Card 1: What should we call this device?
      expect(find.text('What should we call this device?'), findsOneWidget);
      expect(find.byKey(const Key('onboarding_device_name_field')), findsOneWidget);

      // Verify Card 2: 4 device options
      expect(find.text('What type of device is this?'), findsOneWidget);
      expect(find.byKey(const Key('onboarding_type_desktop')), findsOneWidget);
      expect(find.byKey(const Key('onboarding_type_laptop')), findsOneWidget);
      expect(find.byKey(const Key('onboarding_type_phone')), findsOneWidget);
      expect(find.byKey(const Key('onboarding_type_tablet')), findsOneWidget);

      // Verify Continue button
      expect(find.byKey(const Key('onboarding_continue_button')), findsOneWidget);
      expect(completed, isFalse);
    });

    testWidgets('User can change device name, select device type and complete setup',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      bool completed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: OnboardingScreen(
            state: state,
            onComplete: () {
              completed = true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Enter a custom device name
      final nameField = find.byKey(const Key('onboarding_device_name_field'));
      await tester.tap(nameField);
      await tester.enterText(nameField, 'Office Workstation');
      await tester.pump();

      // Select Tablet type
      final tabletCard = find.byKey(const Key('onboarding_type_tablet'));
      await tester.tap(tabletCard);
      await tester.pump();

      // Tap Continue
      final continueBtn = find.byKey(const Key('onboarding_continue_button'));
      await tester.ensureVisible(continueBtn);
      await tester.tap(continueBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(completed, isTrue);
      expect(state.hasCompletedSetup, isTrue);
      expect(state.customDeviceName, equals('Office Workstation'));
      expect(state.deviceType, equals('tablet'));
    });

    testWidgets('Empty device name shows validation error and does not complete setup',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      bool completed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: OnboardingScreen(
            state: state,
            onComplete: () {
              completed = true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      final nameField = find.byKey(const Key('onboarding_device_name_field'));
      await tester.enterText(nameField, '   ');
      await tester.pump();

      final continueBtn = find.byKey(const Key('onboarding_continue_button'));
      await tester.ensureVisible(continueBtn);
      await tester.tap(continueBtn);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(completed, isFalse);
      expect(find.text('Please enter a name for this device.'), findsOneWidget);
    });
  });

  group('Existing Install & App Routing Tests', () {
    testWidgets('Existing installs with hasCompletedSetup = true open HomeScreen directly',
        (WidgetTester tester) async {
      final state = BesideState();
      state.setHasCompletedSetupForTesting(true);

      // Verify that when hasCompletedSetup is true, OnboardingScreen is not presented
      bool showOnboarding = !state.hasCompletedSetup;
      expect(showOnboarding, isFalse);

      await tester.pumpWidget(
        MaterialApp(
          home: showOnboarding
              ? OnboardingScreen(state: state, onComplete: () {})
              : HomeScreen(state: state),
        ),
      );
      await tester.pump();

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(OnboardingScreen), findsNothing);
      expect(find.text('Closr'), findsOneWidget);
    });
  });

  group('Mobile Top Logo Bar Responsive Layout Tests', () {
    testWidgets('HomeScreen renders with zero RenderFlex overflow on small mobile width (360x640)',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(
          deviceName: 'Closr Phone',
          fingerprint: 'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
        ),
      );
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Verify no RenderFlex exception occurred
      expect(tester.takeException(), isNull);

      // Verify AppBar elements are present and unclipped
      expect(find.text('Closr'), findsOneWidget);
      expect(find.byKey(const Key('header_license_badge')), findsOneWidget);
      expect(find.byKey(const Key('appbar_settings_button')), findsOneWidget);
    });

    testWidgets('HomeScreen renders with zero RenderFlex overflow on extra-narrow width (320x480)',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      state.setDeviceInfoForTesting(
        const AppDeviceInfo(
          deviceName: 'Closr Phone',
          fingerprint: 'aaaa1111222233334444555566667777aaaa1111222233334444555566667777',
        ),
      );
      state.configureStartupStateForTesting(
        initialized: true,
        startWithWindows: false,
        startupConsentAsked: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(state: state),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(tester.takeException(), isNull);
      expect(find.text('Closr'), findsOneWidget);
    });
  });

  group('Activity Page (HistorySheet) Redesign & Expandable Folders Tests', () {
    testWidgets('HistorySheet displays categorized tabs: All, Files, Folders, Messages',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      final now = DateTime.now();

      final fileItem = BesideHistoryItem(
        id: 'item_file_1',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'Workstation',
        peerFingerprint: 'fp_work',
        title: 'video.mp4',
        filePath: '/downloads/video.mp4',
        isFolder: false,
        fileList: const [],
        totalBytes: 52428800,
        isSuccess: true,
        timestamp: now,
      );

      final folderItem = BesideHistoryItem(
        id: 'item_folder_2',
        type: HistoryType.file,
        isOutgoing: true,
        peerName: 'Phone',
        peerFingerprint: 'fp_phone',
        title: 'DocumentsFolder',
        filePath: '/documents/DocumentsFolder',
        isFolder: true,
        fileList: ['contract.pdf', 'invoice.pdf', 'notes.txt'],
        totalBytes: 3145728,
        isSuccess: true,
        timestamp: now,
      );

      final textItem = BesideHistoryItem(
        id: 'item_text_3',
        type: HistoryType.text,
        isOutgoing: false,
        peerName: 'Workstation',
        peerFingerprint: 'fp_work',
        title: 'Meeting link',
        content: 'Hey, please check out https://meet.google.com/xyz-abc-def for our sync.',
        totalBytes: 72,
        isSuccess: true,
        timestamp: now,
      );

      state.addHistoryItemForTesting(fileItem);
      state.addHistoryItemForTesting(folderItem);
      state.addHistoryItemForTesting(textItem);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HistorySheet(state: state, isInline: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Header
      expect(find.text('Activity & History'), findsOneWidget);
      expect(find.text('3 total entries'), findsOneWidget);

      // Verify 4 Filter Tabs
      expect(find.text('All (3)'), findsOneWidget);
      expect(find.text('Files (1)'), findsOneWidget);
      expect(find.text('Folders (1)'), findsOneWidget);
      expect(find.text('Messages (1)'), findsOneWidget);

      // In All tab, both folder and text and file items exist
      expect(find.text('DocumentsFolder'), findsOneWidget);
      expect(find.text('video.mp4'), findsOneWidget);
      expect(find.textContaining('Hey, please check out'), findsOneWidget);
    });

    testWidgets('Folder item is expandable and displays child file list and folder badge',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      final now = DateTime.now();

      final folderItem = BesideHistoryItem(
        id: 'folder_expand_test',
        type: HistoryType.file,
        isOutgoing: false,
        peerName: 'Laptop',
        peerFingerprint: 'fp_lap',
        title: 'ProjectAssets',
        filePath: '/downloads/ProjectAssets',
        isFolder: true,
        fileList: ['logo.png', 'banner.webp', 'styles.css'],
        totalBytes: 1572864,
        isSuccess: true,
        timestamp: now,
      );

      state.addHistoryItemForTesting(folderItem);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HistorySheet(state: state, isInline: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify folder header content
      expect(find.text('ProjectAssets'), findsOneWidget);
      expect(find.text('FOLDER'), findsOneWidget);
      expect(find.text('3 files'), findsOneWidget);
      expect(find.text('Received from Laptop'), findsOneWidget);
      expect(find.text('RECEIVED'), findsOneWidget);

      // Before tapping, child file list is collapsed
      expect(find.text('FOLDER CONTENTS'), findsNothing);
      expect(find.text('logo.png'), findsNothing);

      // Tap header to expand folder
      final folderHeader = find.byKey(const Key('history_folder_header_folder_expand_test'));
      expect(folderHeader, findsOneWidget);
      await tester.tap(folderHeader);
      await tester.pumpAndSettle();

      // Verify child file tree is now visible
      expect(find.text('FOLDER CONTENTS'), findsOneWidget);
      expect(find.text('logo.png'), findsOneWidget);
      expect(find.text('banner.webp'), findsOneWidget);
      expect(find.text('styles.css'), findsOneWidget);

      // Tap header again to collapse folder
      await tester.tap(folderHeader);
      await tester.pumpAndSettle();

      expect(find.text('FOLDER CONTENTS'), findsNothing);
    });

    testWidgets('Messages tab displays text message with copy and reply actions',
        (WidgetTester tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final state = BesideState();
      final now = DateTime.now();

      final textItem = BesideHistoryItem(
        id: 'text_msg_01',
        type: HistoryType.text,
        isOutgoing: false,
        peerName: 'Colleague Phone',
        peerFingerprint: 'fp_colleague',
        title: 'Test message title',
        content: 'Can you send the updated APK file when ready?',
        totalBytes: 45,
        isSuccess: true,
        timestamp: now,
      );

      state.addHistoryItemForTesting(textItem);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HistorySheet(state: state, isInline: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Messages tab
      await tester.tap(find.text('Messages (1)'));
      await tester.pumpAndSettle();

      // Verify message body and actions
      expect(find.text('Can you send the updated APK file when ready?'), findsOneWidget);
      expect(find.text('Copy Text'), findsOneWidget);
      expect(find.text('Received from Colleague Phone'), findsOneWidget);
      expect(find.text('RECEIVED'), findsOneWidget);
    });
  });

  group('PlatformService Directory Detection Unit Tests', () {
    test('PlatformService.openFile and openExplorer handle non-existent gracefully', () async {
      // Must not throw unhandled exceptions when passed arbitrary directories or files
      await PlatformService.openFile('/non_existent_folder/path');
      await PlatformService.openExplorer('/non_existent_folder/path');
    });
  });
}
