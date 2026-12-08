import '../models/track.dart';

/// Searches for the first track whose performer or title starts with [query].
///
/// The user asked for "type first letters of the artist or track name and jump
/// to it", so prefix matches win. If there is no prefix match, a substring
/// match is used as a fallback — it feels natural when the metadata contains
/// extra words.
int? findTrackIndexByPrefix(List<Track> tracks, String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return null;

  for (var i = 0; i < tracks.length; i++) {
    if (tracks[i].searchKeys.any((key) => key.startsWith(q))) return i;
  }
  for (var i = 0; i < tracks.length; i++) {
    if (tracks[i].searchKeys.any((key) => key.contains(q))) return i;
  }
  return null;
}

/// Normalizes a search query (trim + lower case).
String normalizeQuery(String query) => query.trim().toLowerCase();
