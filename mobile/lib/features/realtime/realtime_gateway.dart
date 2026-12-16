/// Realtime boundary reserved for a future, explicitly defined WebSocket API.
/// Workout timing remains local and does not depend on a socket connection.
abstract interface class RealtimeGateway {
  Future<void> connect();
  Future<void> disconnect();
}

class DeferredRealtimeGateway implements RealtimeGateway {
  @override
  Future<void> connect() async {
    throw UnsupportedError(
      'Kontrakt WebSocket nie został jeszcze zdefiniowany.',
    );
  }

  @override
  Future<void> disconnect() async {}
}
