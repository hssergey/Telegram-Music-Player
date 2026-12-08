import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'services/app_controller.dart';
import 'theme/app_theme.dart';
import 'ui/screens/chat_selection_screen.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/login_screen.dart';
import 'ui/screens/splash_screen.dart';

class TgMusicApp extends StatefulWidget {
  const TgMusicApp({super.key, required this.controller});

  final AppController controller;

  @override
  State<TgMusicApp> createState() => _TgMusicAppState();
}

class _TgMusicAppState extends State<TgMusicApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      widget.controller.saveNow();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ChangeNotifierProvider<AppController>.value(
      value: widget.controller,
      child: MaterialApp(
        title: 'TG Music',
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(),
        home: const RootGate(),
      ),
    );
  }
}

class RootGate extends StatelessWidget {
  const RootGate({super.key});

  @override
  Widget build(BuildContext context) {
    final phase = context.select<AppController, AppPhase>(
      (controller) => controller.phase,
    );

    final screen = switch (phase) {
      AppPhase.booting => const SplashScreen(key: ValueKey<String>('splash')),
      AppPhase.login => const LoginScreen(key: ValueKey<String>('login')),
      AppPhase.chatSelection => const ChatSelectionScreen(
        key: ValueKey<String>('chats'),
      ),
      AppPhase.home => const HomeScreen(key: ValueKey<String>('home')),
    };

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 320),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: screen,
    );
  }
}
