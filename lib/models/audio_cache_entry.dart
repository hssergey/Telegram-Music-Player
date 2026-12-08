/// Metadata for one audio file downloaded by the player.
///
/// TDLib does not expose a "last accessed" timestamp for cached files, so the
/// app keeps its own index and uses it for age-based cache eviction.
///
/// The index is keyed by the file's stable remote `unique_id`, because TDLib
/// `file_id` values can change between application restarts.
class AudioCacheEntry {
  const AudioCacheEntry({
    required this.key,
    required this.fileId,
    required this.lastUsedMs,
    required this.size,
    this.chatId,
    this.messageId,
    this.uniqueId = '',
  });

  /// Stable key in the index: `uniqueId`, or `file:<id>` as a fallback.
  final String key;

  /// Last known TDLib file id. May be stale after a restart; [chatId] and
  /// [messageId] are used to resolve a fresh one when deleting.
  final int fileId;

  final int? chatId;
  final int? messageId;
  final String uniqueId;

  /// Unix timestamp (ms) of the last download or playback.
  final int lastUsedMs;

  /// File size in bytes (best effort; used for reporting freed space).
  final int size;

  bool isExpired(DateTime now, Duration retention) =>
      lastUsedMs < now.subtract(retention).millisecondsSinceEpoch;

  AudioCacheEntry touch(DateTime now, {int? size}) => AudioCacheEntry(
    key: key,
    fileId: fileId,
    chatId: chatId,
    messageId: messageId,
    uniqueId: uniqueId,
    lastUsedMs: now.millisecondsSinceEpoch,
    size: size ?? this.size,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'fileId': fileId,
    if (chatId != null) 'chatId': chatId,
    if (messageId != null) 'messageId': messageId,
    if (uniqueId.isNotEmpty) 'uniqueId': uniqueId,
    'lastUsedMs': lastUsedMs,
    'size': size,
  };

  static AudioCacheEntry? fromJson(String key, Map<String, dynamic> json) {
    final fileId = (json['fileId'] as num?)?.toInt();
    final lastUsedMs = (json['lastUsedMs'] as num?)?.toInt();
    if (fileId == null || lastUsedMs == null) return null;
    return AudioCacheEntry(
      key: key,
      fileId: fileId,
      chatId: (json['chatId'] as num?)?.toInt(),
      messageId: (json['messageId'] as num?)?.toInt(),
      uniqueId: json['uniqueId'] as String? ?? '',
      lastUsedMs: lastUsedMs,
      size: (json['size'] as num?)?.toInt() ?? 0,
    );
  }
}
