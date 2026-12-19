/// Signs the user in to the API with an external identity provider.
abstract interface class AuthGateway {
  bool get isSignedIn;

  /// The signed-in user's ID once the backend issued a token in this run;
  /// null while signed out or before the first refresh.
  String? get accountId;

  /// Emits the signed-in state after each change, including a session the
  /// backend ended.
  Stream<bool> get sessionChanges;

  /// Loads a stored session; an offline start keeps it.
  Future<bool> restoreSession();

  Future<void> signInWithGoogle();

  /// Signs out on this device. Returns whether the backend also revoked the
  /// session; offline it expires there on its own.
  Future<bool> signOut();
}

/// One account's data on the device.
abstract interface class LocalAccountData {
  /// Ties the local data to [accountId]. Data bound to another account is
  /// removed first, as on sign-out; data created while signed out joins this
  /// account. Returns whether data was removed.
  Future<bool> bindTo(String accountId);

  /// Removes private plans, history, sessions, drafts, the sync queue,
  /// favorites and the last plan in one transaction. Device settings, boards
  /// and shared plans stay.
  Future<void> clear();
}
