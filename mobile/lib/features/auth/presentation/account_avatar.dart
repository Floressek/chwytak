import 'package:material_ui/material_ui.dart';

import '../domain/account_profile.dart';

/// The account's Google photo. Its first letter shows while the photo loads,
/// offline and when the account has no photo; [fallback] shows without a
/// profile.
class AccountAvatar extends StatelessWidget {
  const AccountAvatar({
    super.key,
    required this.profile,
    required this.radius,
    this.fallback = const Icon(Icons.person_rounded),
  });

  final AccountProfile? profile;
  final double radius;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final profile = this.profile;
    final photoUrl = profile?.photoUrl;
    return CircleAvatar(
      radius: radius,
      backgroundColor: colors.primaryContainer,
      foregroundColor: colors.onPrimaryContainer,
      foregroundImage: photoUrl == null ? null : NetworkImage(photoUrl),
      // Handled so a failed download leaves the letter instead of an error.
      onForegroundImageError: photoUrl == null ? null : (_, _) {},
      child: profile == null
          ? fallback
          : Text(profile.label.characters.first.toUpperCase()),
    );
  }
}
