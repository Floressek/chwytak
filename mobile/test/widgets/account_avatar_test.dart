import 'package:chwytak/features/auth/domain/account_profile.dart';
import 'package:chwytak/features/auth/presentation/account_avatar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  Future<void> show(WidgetTester tester, AccountProfile? profile) =>
      tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(child: AccountAvatar(profile: profile, radius: 20)),
          ),
        ),
      );

  testWidgets('a photo that fails to load leaves the first letter', (
    tester,
  ) async {
    // Tests answer every image download with an HTTP error.
    await show(
      tester,
      AccountProfile(
        email: 'climber@example.com',
        displayName: 'ada Climber',
        photoUrl: 'https://example.com/ada.png',
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('A'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an account without a name shows its email initial', (
    tester,
  ) async {
    await show(tester, AccountProfile(email: 'climber@example.com'));

    expect(find.text('C'), findsOneWidget);
  });

  testWidgets('without a profile the fallback shows', (tester) async {
    await show(tester, null);

    expect(find.byIcon(Icons.person_rounded), findsOneWidget);
  });
}
