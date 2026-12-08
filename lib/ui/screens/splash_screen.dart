import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../services/app_controller.dart';
import '../../services/telegram/telegram_client.dart';
import '../../theme/app_theme.dart';
import '../widgets/app_background.dart';

class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final status = switch (controller.connection) {
      TelegramConnection.connecting => 'Подключаемся к Telegram…',
      TelegramConnection.connectingToProxy => 'Подключаемся через прокси…',
      TelegramConnection.waitingForNetwork => 'Ожидаем подключение к сети…',
      TelegramConnection.updating => 'Обновляем данные…',
      TelegramConnection.offline => 'Нет соединения с Telegram…',
      TelegramConnection.ready => 'Загружаем ваши чаты…',
    };

    return Scaffold(
      body: AppBackground(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0.85, end: 1),
                duration: const Duration(milliseconds: 900),
                curve: Curves.easeOutBack,
                builder: (context, scale, child) =>
                    Transform.scale(scale: scale, child: child),
                child: Container(
                  width: 92,
                  height: 92,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(30),
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: <Color>[AppColors.primary, AppColors.pink],
                    ),
                    boxShadow: <BoxShadow>[
                      BoxShadow(
                        color: AppColors.primaryDeep.withValues(alpha: 0.5),
                        blurRadius: 50,
                        offset: const Offset(0, 18),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.graphic_eq_rounded,
                    size: 52,
                    color: Color(0xFF160B2B),
                  ),
                ),
              ),
              const SizedBox(height: 30),
              Text(
                'TG Music',
                style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 26),
              const SizedBox(
                width: 150,
                child: LinearProgressIndicator(minHeight: 3),
              ),
              const SizedBox(height: 16),
              Text(
                status,
                style: const TextStyle(
                  color: AppColors.textDim,
                  fontSize: 13,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
