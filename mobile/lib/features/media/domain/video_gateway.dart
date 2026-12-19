/// Fetches a short-lived URL for an instructional video stored privately.
/// The app never stores the signed URL or the video bytes persistently.
abstract interface class VideoGateway {
  Future<Uri> getPlaybackUri(String workoutId, int version);
}
