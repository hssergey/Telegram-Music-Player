import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/app_controller.dart';
import '../../theme/app_theme.dart';
import '../../utils/format.dart';
import 'avatars.dart';

/// Compact player pinned to the bottom of the home screen.
class NowPlayingBar extends StatelessWidget {
  const NowPlayingBar({super.key, required this.onOpenPlaylist});

  final void Function(int chatId) onOpenPlaylist;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final track = controller.currentTrack;
    if (track == null) return const SizedBox.shrink();

    return GestureDetector(
      onTap: () => onOpenPlaylist(track.chatId),
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF120E1A),
          border: Border(top: BorderSide(color: AppColors.divider)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              _ProgressLine(controller: controller),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
                child: Row(
                  children: <Widget>[
                    TrackArtwork(
                      seed: track.messageId,
                      size: 44,
                      playing: controller.isPlaying,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            track.displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            track.displayPerformer,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppColors.textDim,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    _MiniActionButton(
                      icon: controller.isLoadingTrack
                          ? null
                          : controller.isPlaying
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      busy: controller.isLoadingTrack,
                      onPressed: controller.togglePlayPause,
                    ),
                    _MiniActionButton(
                      icon: Icons.skip_next_rounded,
                      onPressed: controller.next,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProgressLine extends StatelessWidget {
  const _ProgressLine({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Duration>(
      valueListenable: controller.positionNotifier,
      builder: (context, position, _) {
        return ValueListenableBuilder<Duration>(
          valueListenable: controller.durationNotifier,
          builder: (context, duration, _) {
            final total = duration.inMilliseconds;
            final value = total <= 0
                ? 0.0
                : (position.inMilliseconds / total).clamp(0.0, 1.0);
            return LinearProgressIndicator(
              value: value,
              minHeight: 2,
              backgroundColor: AppColors.surfaceHigh,
            );
          },
        );
      },
    );
  }
}

class _MiniActionButton extends StatelessWidget {
  const _MiniActionButton({
    required this.icon,
    required this.onPressed,
    this.busy = false,
  });

  final IconData? icon;
  final VoidCallback onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      icon: busy
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon, size: 26),
      color: AppColors.text,
      visualDensity: VisualDensity.compact,
    );
  }
}

/// Full player used at the bottom of the playlist screen.
class PlayerPanel extends StatefulWidget {
  const PlayerPanel({super.key});

  @override
  State<PlayerPanel> createState() => _PlayerPanelState();
}

class _PlayerPanelState extends State<PlayerPanel> {
  double? _dragMilliseconds;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final track = controller.currentTrack;

    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF0F0B16),
        border: Border(top: BorderSide(color: AppColors.divider)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Color(0x66000000),
            blurRadius: 30,
            offset: Offset(0, -8),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 12),
          child: track == null
              ? const _NoTrack()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        TrackArtwork(
                          seed: track.messageId,
                          size: 48,
                          playing: controller.isPlaying,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                track.displayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                track.displayPerformer,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.textDim,
                                  fontSize: 12.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        if (MediaQuery.sizeOf(context).width >= 520)
                          _StatusChip(controller: controller),
                      ],
                    ),
                    const SizedBox(height: 4),
                    _SeekBar(
                      controller: controller,
                      dragMilliseconds: _dragMilliseconds,
                      onDrag: (value) =>
                          setState(() => _dragMilliseconds = value),
                      onDragEnd: (value) {
                        setState(() => _dragMilliseconds = null);
                        controller.seek(
                          Duration(milliseconds: value.round()),
                        );
                      },
                    ),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final showVolume = constraints.maxWidth >= 520;
                        return Row(
                          children: <Widget>[
                            const SizedBox(width: 2),
                            Expanded(
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[
                                  _ControlButton(
                                    icon: Icons.skip_previous_rounded,
                                    size: 30,
                                    onPressed: controller.previous,
                                    tooltip: 'Предыдущий трек',
                                  ),
                                  const SizedBox(width: 18),
                                  _PlayButton(controller: controller),
                                  const SizedBox(width: 18),
                                  _ControlButton(
                                    icon: Icons.skip_next_rounded,
                                    size: 30,
                                    onPressed: controller.next,
                                    tooltip: 'Следующий трек',
                                  ),
                                ],
                              ),
                            ),
                            if (showVolume)
                              SizedBox(
                                width: 132,
                                child: Row(
                                  children: <Widget>[
                                    Icon(
                                      controller.volume == 0
                                          ? Icons.volume_off_rounded
                                          : Icons.volume_up_rounded,
                                      size: 18,
                                      color: AppColors.textDim,
                                    ),
                                    Expanded(
                                      child: Slider(
                                        value: controller.volume,
                                        onChanged: controller.setVolume,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _SeekBar extends StatelessWidget {
  const _SeekBar({
    required this.controller,
    required this.dragMilliseconds,
    required this.onDrag,
    required this.onDragEnd,
  });

  final AppController controller;
  final double? dragMilliseconds;
  final ValueChanged<double> onDrag;
  final ValueChanged<double> onDragEnd;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<Duration>(
      valueListenable: controller.positionNotifier,
      builder: (context, position, _) {
        return ValueListenableBuilder<Duration>(
          valueListenable: controller.durationNotifier,
          builder: (context, duration, _) {
            final totalMs = math.max(duration.inMilliseconds, 1);
            final positionMs = (dragMilliseconds ??
                    position.inMilliseconds.toDouble())
                .clamp(0.0, totalMs.toDouble());
            return Column(
              children: <Widget>[
                SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 3,
                    thumbShape:
                        const RoundSliderThumbShape(enabledThumbRadius: 5),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 12),
                  ),
                  child: Slider(
                    value: positionMs,
                    max: totalMs.toDouble(),
                    onChanged: (value) => onDrag(value),
                    onChangeEnd: (value) => onDragEnd(value),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: <Widget>[
                      Text(
                        formatDuration(
                          Duration(milliseconds: positionMs.round()),
                        ),
                        style: const TextStyle(
                          color: AppColors.textFaint,
                          fontSize: 11,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                      Text(
                        formatDuration(duration),
                        style: const TextStyle(
                          color: AppColors.textFaint,
                          fontSize: 11,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: controller.togglePlayPause,
      child: Container(
        width: 58,
        height: 58,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: <Color>[AppColors.primary, AppColors.pink],
          ),
          boxShadow: <BoxShadow>[
            BoxShadow(
              color: AppColors.primaryDeep.withValues(alpha: 0.45),
              blurRadius: 22,
              offset: const Offset(0, 6),
            ),
          ],
        ),
        child: controller.isLoadingTrack
            ? const Padding(
                padding: EdgeInsets.all(18),
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: Color(0xFF160B2B),
                ),
              )
            : Icon(
                controller.isPlaying
                    ? Icons.pause_rounded
                    : Icons.play_arrow_rounded,
                size: 34,
                color: const Color(0xFF160B2B),
              ),
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.onPressed,
    required this.tooltip,
    this.size = 24,
  });

  final IconData icon;
  final VoidCallback onPressed;
  final String tooltip;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: onPressed,
        icon: Icon(icon, size: size),
        color: AppColors.text,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    if (controller.isLoadingTrack) {
      return ValueListenableBuilder<double>(
        valueListenable: controller.downloadProgressNotifier,
        builder: (context, progress, _) {
          final label = progress >= 0
              ? 'Загрузка ${(progress * 100).round()}%'
              : 'Загрузка…';
          return _Pill(
            icon: Icons.download_rounded,
            label: label,
            color: AppColors.primary,
          );
        },
      );
    }
    if (controller.isPrefetchingNext) {
      return const _Pill(
        icon: Icons.cloud_download_outlined,
        label: 'Кэшируем следующий',
        color: AppColors.textDim,
      );
    }
    return const SizedBox.shrink();
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.22)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(color: color, fontSize: 11.5),
          ),
        ],
      ),
    );
  }
}

class _NoTrack extends StatelessWidget {
  const _NoTrack();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      height: 78,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: <Widget>[
          Icon(Icons.music_note_outlined, color: AppColors.textFaint),
          SizedBox(width: 10),
          Text(
            'Выберите композицию, чтобы начать воспроизведение',
            style: TextStyle(color: AppColors.textFaint, fontSize: 12.5),
          ),
        ],
      ),
    );
  }
}
