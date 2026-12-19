/// Signs the user in to the API with an external identity provider.
abstract interface class AuthGateway {
  bool get isSignedIn;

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
  /// Removes private plans, history, sessions, drafts, the sync queue,
  /// favorites and the last plan in one transaction. Device settings, boards
  /// and shared plans stay.
  Future<void> clear();
}
