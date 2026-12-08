import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/track.dart';
import '../../services/app_controller.dart';
import '../../theme/app_theme.dart';
import '../../utils/format.dart';
import '../../utils/search.dart';
import '../widgets/app_background.dart';
import '../widgets/avatars.dart';
import '../widgets/fast_scrollbar.dart';
import '../widgets/player.dart';

class PlaylistScreen extends StatefulWidget {
  const PlaylistScreen({super.key, required this.chatId});

  final int chatId;

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  static const double _itemExtent = 72;

  final ScrollController _scroll = ScrollController();
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  int? _lastCurrentIndex;
  bool _didInitialScroll = false;

  @override
  void initState() {
    super.initState();
    context.read<AppController>().notePlaylistOpened(widget.chatId);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _jumpToIndex(int index) {
    if (!_scroll.hasClients) return;
    final viewport = _scroll.position.viewportDimension;
    final target = (index * _itemExtent - viewport / 2 + _itemExtent / 2).clamp(
      0.0,
      _scroll.position.maxScrollExtent,
    );
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
    );
  }

  void _onSearchChanged(String value, List<Track> tracks) {
    final index = findTrackIndexByPrefix(tracks, value);
    if (index != null) _jumpToIndex(index);
  }

  void _scheduleAutoScroll(int? index) {
    if (index == null || index < 0 || _search.text.trim().isNotEmpty) return;
    if (_lastCurrentIndex == index) return;
    _lastCurrentIndex = index;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _jumpToIndex(index);
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final playlist = controller.playlistFor(widget.chatId);
    final tracks = playlist?.tracks ?? const <Track>[];
    final title = playlist?.chat.title ?? 'Плейлист';

    final currentIndex = controller.currentTrack?.chatId == widget.chatId
        ? controller.currentIndex
        : null;
    final showFastScrollbar = FastScrollbar.shouldShow(context);

    if (!_didInitialScroll && currentIndex != null && currentIndex >= 0) {
      _didInitialScroll = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _jumpToIndex(currentIndex);
      });
    } else {
      _scheduleAutoScroll(currentIndex);
    }

    return Scaffold(
      body: AppBackground(
        child: SafeArea(
          child: Column(
            children: <Widget>[
              _Header(
                title: title,
                subtitle: playlist == null
                    ? 'Плейлист не найден'
                    : '${tracksCount(tracks.length)} · '
                          '${formatDuration(Duration(seconds: playlist.totalDurationSeconds))}',
                scanning: controller.scanning,
                onBack: () => Navigator.of(context).maybePop(),
                onRefresh: playlist == null || controller.scanning
                    ? null
                    : () => controller.refreshPlaylist(widget.chatId),
              ),
              if (controller.error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: _ErrorRow(
                    message: controller.error!,
                    onDismiss: controller.clearError,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: TextField(
                  controller: _search,
                  focusNode: _searchFocus,
                  onChanged: (value) => _onSearchChanged(value, tracks),
                  onSubmitted: (value) => _onSearchChanged(value, tracks),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Поиск: исполнитель или название',
                    prefixIcon: const Icon(Icons.search_rounded, size: 20),
                    isDense: true,
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () {
                              _search.clear();
                              setState(() {});
                            },
                          ),
                  ),
                ),
              ),
              if (controller.scanning) const _ScanningLine(),
              Expanded(
                child: tracks.isEmpty
                    ? _EmptyPlaylist(
                        onRefresh: controller.scanning
                            ? null
                            : () => controller.refreshPlaylist(widget.chatId),
                      )
                    : FastScrollbar(
                        controller: _scroll,
                        child: ListView.builder(
                          controller: _scroll,
                          padding: EdgeInsets.only(
                            top: 4,
                            bottom: 12,
                            right: showFastScrollbar ? 18 : 0,
                          ),
                          itemExtent: _itemExtent,
                          itemCount: tracks.length,
                          itemBuilder: (context, index) {
                            final track = tracks[index];
                            final current = controller.isCurrentTrack(track);
                            return _TrackTile(
                              track: track,
                              index: index,
                              current: current,
                              playing: current && controller.isPlaying,
                              onTap: () => controller.playTrack(track),
                            );
                          },
                        ),
                      ),
              ),
              const PlayerPanel(),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.title,
    required this.subtitle,
    required this.scanning,
    required this.onBack,
    required this.onRefresh,
  });

  final String title;
  final String subtitle;
  final bool scanning;
  final VoidCallback onBack;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 12, 10),
      child: Row(
        children: <Widget>[
          IconButton(
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back_rounded),
            tooltip: 'Назад',
          ),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: AppColors.textDim,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: onRefresh,
            tooltip: 'Пересканировать чат',
            icon: scanning
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
    );
  }
}

class _TrackTile extends StatelessWidget {
  const _TrackTile({
    required this.track,
    required this.index,
    required this.current,
    required this.playing,
    required this.onTap,
  });

  final Track track;
  final int index;
  final bool current;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textColor = current ? AppColors.primary : AppColors.text;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: Material(
        color: current
            ? AppColors.primary.withValues(alpha: 0.09)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: <Widget>[
                SizedBox(
                  width: 36,
                  child: Center(
                    child: current
                        ? Equalizer(
                            playing: playing,
                            size: 17,
                            color: AppColors.primary,
                          )
                        : Text(
                            '${index + 1}'.padLeft(2, '0'),
                            style: const TextStyle(
                              color: AppColors.textFaint,
                              fontSize: 12,
                              fontFeatures: <FontFeature>[
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        track.displayTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: textColor,
                          fontSize: 14.5,
                          fontWeight: current
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        track.displayPerformer,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: current
                              ? AppColors.primary.withValues(alpha: 0.65)
                              : AppColors.textDim,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Text(
                  formatDuration(track.duration),
                  style: const TextStyle(
                    color: AppColors.textFaint,
                    fontSize: 12,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
                const SizedBox(width: 6),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ScanningLine extends StatelessWidget {
  const _ScanningLine();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.only(bottom: 6),
      child: LinearProgressIndicator(minHeight: 2),
    );
  }
}

class _EmptyPlaylist extends StatelessWidget {
  const _EmptyPlaylist({required this.onRefresh});

  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(
            Icons.library_music_outlined,
            size: 44,
            color: AppColors.textFaint,
          ),
          const SizedBox(height: 12),
          const Text(
            'В этом чате пока нет аудио',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          const Text(
            'Добавьте музыку в Telegram или обновите плейлист',
            style: TextStyle(color: AppColors.textDim, fontSize: 12.5),
          ),
          const SizedBox(height: 14),
          TextButton.icon(
            onPressed: onRefresh,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Обновить'),
          ),
        ],
      ),
    );
  }
}

class _ErrorRow extends StatelessWidget {
  const _ErrorRow({required this.message, required this.onDismiss});

  final String message;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(
            Icons.error_outline_rounded,
            size: 18,
            color: AppColors.danger,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Color(0xFFFFB3BF), fontSize: 12),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close_rounded, size: 17),
            color: const Color(0xFFFFB3BF),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
