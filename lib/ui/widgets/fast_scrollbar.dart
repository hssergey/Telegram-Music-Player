import 'package:flutter/material.dart';

/// A wide, always-visible scrollbar for touch devices.
///
/// Desktop platforms already get an automatic scrollbar from Flutter's
/// ScrollBehavior, so this widget is a no-op there (and does not create a
/// duplicate).
class FastScrollbar extends StatelessWidget {
  const FastScrollbar({
    super.key,
    required this.controller,
    required this.child,
  });

  final ScrollController controller;
  final Widget child;

  static bool shouldShow(BuildContext context) {
    final platform = Theme.of(context).platform;
    return platform == TargetPlatform.android || platform == TargetPlatform.iOS;
  }

  @override
  Widget build(BuildContext context) {
    if (!shouldShow(context)) return child;
    return Scrollbar(
      controller: controller,
      thumbVisibility: true,
      trackVisibility: true,
      interactive: true,
      thickness: 12,
      radius: const Radius.circular(6),
      child: child,
    );
  }
}
