import 'package:chwytak/features/auth/domain/account_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('blank name and photo count as missing', () {
    final profile = AccountProfile(
      email: 'climber@example.com',
      displayName: '  ',
      photoUrl: '',
    );

    expect(profile.displayName, isNull);
    expect(profile.photoUrl, isNull);
    expect(profile.label, 'climber@example.com');
  });

  test('the label is the name when Google gives one', () {
    final profile = AccountProfile(
      email: 'climber@example.com',
      displayName: ' Ada Climber ',
    );

    expect(profile.label, 'Ada Climber');
  });

  test('a stored profile decodes to the same profile', () {
    final full = AccountProfile(
      email: 'climber@example.com',
      displayName: 'Ada Climber',
      photoUrl: 'https://example.com/ada.png',
    );
    final bare = AccountProfile(email: 'climber@example.com');

    expect(AccountProfile.tryDecode(full.encode()), full);
    expect(AccountProfile.tryDecode(bare.encode()), bare);
  });

  test('an unreadable stored profile counts as no profile', () {
    for (final stored in [
      null,
      '',
      'not json',
      '[]',
      '{"display_name": "Ada", "photo_url": null}',
      '{"email": 7, "display_name": null, "photo_url": null}',
    ]) {
      expect(AccountProfile.tryDecode(stored), isNull, reason: '$stored');
    }
  });
}
