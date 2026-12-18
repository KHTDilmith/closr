import 'package:flutter_test/flutter_test.dart';
import 'package:app_windows/main.dart';
import 'package:app_windows/screens/home_screen.dart';
import 'package:app_windows/screens/splash_screen.dart';

void main() {
  testWidgets('BesideApp smoke test renders HomeScreen when splash disabled', (WidgetTester tester) async {
    await tester.pumpWidget(const BesideApp(showSplash: false));
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('Closr'), findsOneWidget);
  });

  testWidgets('BesideApp initial launch renders animated SplashScreen', (WidgetTester tester) async {
    await tester.pumpWidget(const BesideApp(showSplash: true));
    expect(find.byType(SplashScreen), findsOneWidget);
    expect(find.text('Closr'), findsOneWidget);
    expect(find.text('Wire-Speed Local Peer Sharing'), findsOneWidget);
  });
}
