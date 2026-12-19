import 'dart:convert';

/// The Google profile shown for the signed-in account. It stays on the
/// device; the backend keeps only the account's stable subject.
class AccountProfile {
  /// Blank names and photo addresses count as missing.
  AccountProfile({required this.email, String? displayName, String? photoUrl})
    : displayName = _present(displayName),
      photoUrl = _present(photoUrl);

  final String email;
  final String? displayName;
  final String? photoUrl;

  /// The name, or the email address when Google gives no name.
  String get label => displayName ?? email;

  /// Restores a profile saved by [encode]; anything unreadable counts as no
  /// profile.
  static AccountProfile? tryDecode(String? stored) {
    if (stored == null) return null;
    try {
      if (jsonDecode(stored) case {
        'email': final String email,
        'display_name': final String? displayName,
        'photo_url': final String? photoUrl,
      }) {
        return AccountProfile(
          email: email,
          displayName: displayName,
          photoUrl: photoUrl,
        );
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  String encode() => jsonEncode({
    'email': email,
    'display_name': displayName,
    'photo_url': photoUrl,
  });

  @override
  bool operator ==(Object other) =>
      other is AccountProfile &&
      other.email == email &&
      other.displayName == displayName &&
      other.photoUrl == photoUrl;

  @override
  int get hashCode => Object.hash(email, displayName, photoUrl);

  static String? _present(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }
}
