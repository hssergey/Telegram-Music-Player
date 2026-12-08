import 'package:flutter/material.dart';

import '../../models/chat.dart';
import '../../theme/app_theme.dart';

class ChatAvatar extends StatelessWidget {
  const ChatAvatar({super.key, required this.chat, this.size = 48});

  final TgChat chat;
  final double size;

  static const List<List<Color>> _palettes = <List<Color>>[
    <Color>[Color(0xFF8B5CF6), Color(0xFF4C1D95)],
    <Color>[Color(0xFFF472B6), Color(0xFF9D174D)],
    <Color>[Color(0xFF38BDF8), Color(0xFF075985)],
    <Color>[Color(0xFF34D399), Color(0xFF065F46)],
    <Color>[Color(0xFFFBBF24), Color(0xFF92400E)],
    <Color>[Color(0xFFFB7185), Color(0xFF881337)],
  ];

  @override
  Widget build(BuildContext context) {
    final palette = _palettes[chat.id.abs() % _palettes.length];
    final icon = switch (chat.kind) {
      ChatKind.channel => Icons.campaign_rounded,
      ChatKind.group => Icons.groups_rounded,
      ChatKind.private => Icons.person_rounded,
    };

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.32),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: palette,
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: palette.first.withValues(alpha: 0.28),
            blurRadius: size * 0.4,
            offset: Offset(0, size * 0.12),
          ),
        ],
      ),
      child: chat.isSavedMessages
          ? Icon(
              Icons.bookmark_rounded,
              color: Colors.white,
              size: size * 0.46,
            )
          : Stack(
              alignment: Alignment.center,
              children: <Widget>[
                Text(
                  chat.initials,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: size * 0.36,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.5,
                  ),
                ),
                Positioned(
                  right: size * 0.07,
                  bottom: size * 0.07,
                  child: Icon(
                    icon,
                    size: size * 0.26,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
              ],
            ),
    );
  }
}

class TrackArtwork extends StatelessWidget {
  const TrackArtwork({
    super.key,
    required this.seed,
    this.size = 52,
    this.playing = false,
  });

  final int seed;
  final double size;
  final bool playing;

  @override
  Widget build(BuildContext context) {
    final palette = ChatAvatar._palettes[seed.abs() % ChatAvatar._palettes.length];
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[palette.first, palette.last],
        ),
      ),
      child: Stack(
        alignment: Alignment.center,
        children: <Widget>[
          Container(
            width: size * 0.62,
            height: size * 0.62,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.22),
                width: 1.2,
              ),
            ),
          ),
          Icon(
            playing ? Icons.graphic_eq_rounded : Icons.music_note_rounded,
            size: size * 0.42,
            color: Colors.white.withValues(alpha: 0.92),
          ),
        ],
      ),
    );
  }
}

/// Small animated "equalizer" shown next to the playing track.
class Equalizer extends StatefulWidget {
  const Equalizer({super.key, this.playing = true, this.color, this.size = 18});

  final bool playing;
  final Color? color;
  final double size;

  @override
  State<Equalizer> createState() => _EqualizerState();
}

class _EqualizerState extends State<Equalizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
    if (widget.playing) _controller.repeat();
  }

  @override
  void didUpdateWidget(Equalizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.playing && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? AppColors.primary;
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: List<Widget>.generate(3, (index) {
              final phase = _controller.value * 2 * 3.14159 + index * 1.7;
              final height = widget.playing
                  ? widget.size * (0.35 + 0.62 * ((1 + _sin(phase)) / 2))
                  : widget.size * 0.35;
              return Container(
                width: widget.size * 0.22,
                height: height,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2),
                ),
              );
            }),
          );
        },
      ),
    );
  }

  static double _sin(double value) {
    // Small local approximation keeps the widget dependency-free.
    var x = value % (2 * 3.141592653589793);
    if (x > 3.141592653589793) x -= 2 * 3.141592653589793;
    final x2 = x * x;
    return x * (1 - x2 / 6 + x2 * x2 / 120);
  }
}
