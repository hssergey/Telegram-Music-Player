import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// Dark gradient background with two soft glows.
class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            AppColors.backgroundAlt,
            AppColors.background,
            Color(0xFF070509),
          ],
        ),
      ),
      child: Stack(
        children: <Widget>[
          Positioned(
            top: -180,
            right: -120,
            child: _Glow(
              color: AppColors.primaryDeep.withValues(alpha: 0.22),
              size: 420,
            ),
          ),
          Positioned(
            bottom: -220,
            left: -160,
            child: _Glow(
              color: AppColors.pink.withValues(alpha: 0.10),
              size: 460,
            ),
          ),
          Positioned.fill(
            child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
          ),
        ],
      ),
    );
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.color, required this.size});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: <Color>[color, color.withValues(alpha: 0)],
          ),
        ),
      ),
    );
  }
}
