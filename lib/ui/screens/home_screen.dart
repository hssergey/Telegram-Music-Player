import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/playlist.dart';
import '../../services/app_controller.dart';
import '../../theme/app_theme.dart';
import '../../utils/format.dart';
import '../widgets/app_background.dart';
import '../widgets/avatars.dart';
import '../widgets/buttons.dart';
import '../widgets/player.dart';
import 'playlist_screen.dart';

/// Hosts the nested navigator: home (playlist list) + playlist screens.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _maybeAutoOpen());
  }

  void _maybeAutoOpen() {
    if (!mounted) return;
    final controller = context.read<AppController>();
    final chatId = controller.takeAutoOpenPlaylistChatId();
    if (chatId == null) return;
    _openPlaylist(chatId);
  }

  void _openPlaylist(int chatId) {
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => PlaylistScreen(chatId: chatId),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Lets the Android system back button close the opened playlist instead of
    // leaving the app.
    return NavigatorPopHandler<Object?>(
      onPopWithResult: (_) => _navigatorKey.currentState?.maybePop(),
      child: Navigator(
        key: _navigatorKey,
        onGenerateRoute: (settings) => MaterialPageRoute<void>(
          settings: settings,
          builder: (_) => HomeLibraryPage(onOpenPlaylist: _openPlaylist),
        ),
      ),
    );
  }
}

class HomeLibraryPage extends StatelessWidget {
  const HomeLibraryPage({super.key, required this.onOpenPlaylist});

  final void Function(int chatId) onOpenPlaylist;

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final playlists = controller.playlists;

    return Scaffold(
      body: AppBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              _Header(controller: controller, playlists: playlists),
              if (controller.error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                  child: ErrorBanner(
                    message: controller.error!,
                    onDismiss: controller.clearError,
                  ),
                ),
              Expanded(
                child: playlists.isEmpty
                    ? _EmptyLibrary(
                        onChoose: controller.openChatSelection,
                      )
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 6, 20, 18),
                        itemCount: playlists.length,
                        itemBuilder: (context, index) {
                          final playlist = playlists[index];
                          final currentTrack = controller.currentTrack;
                          final isCurrent =
                              currentTrack?.chatId == playlist.chat.id;
                          return _PlaylistCard(
                            playlist: playlist,
                            current: isCurrent,
                            nowPlayingTitle:
                                isCurrent ? currentTrack?.displayTitle : null,
                            playing: controller.isPlaying,
                            onTap: () => onOpenPlaylist(playlist.chat.id),
                          );
                        },
                      ),
              ),
              NowPlayingBar(onOpenPlaylist: onOpenPlaylist),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.controller, required this.playlists});

  final AppController controller;
  final List<Playlist> playlists;

  int get _totalTracks =>
      playlists.fold(0, (sum, playlist) => sum + playlist.tracks.length);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 20, 12, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Text(
                      'Моя музыка',
                      style: Theme.of(context).textTheme.headlineMedium
                          ?.copyWith(
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                          ),
                    ),
                    if (controller.isDemoMode) ...<Widget>[
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Text(
                          'ДЕМО',
                          style: TextStyle(
                            color: AppColors.primary,
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Text(
                  playlists.isEmpty
                      ? 'Здесь будут ваши плейлисты из Telegram'
                      : '${chatsCount(playlists.length)} · '
                            '${tracksCount(_totalTracks)}',
                  style: const TextStyle(
                    color: AppColors.textDim,
                    fontSize: 13,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: () => _showMenu(context, controller),
            icon: const Icon(Icons.more_horiz_rounded),
            tooltip: 'Настройки',
          ),
        ],
      ),
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({
    required this.playlist,
    required this.current,
    required this.nowPlayingTitle,
    required this.playing,
    required this.onTap,
  });

  final Playlist playlist;
  final bool current;
  final String? nowPlayingTitle;
  final bool playing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final tracks = playlist.tracks;
    final duration = Duration(seconds: playlist.totalDurationSeconds);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: AppColors.surface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: current
                    ? AppColors.primary.withValues(alpha: 0.45)
                    : AppColors.divider,
              ),
            ),
            child: Row(
              children: <Widget>[
                ChatAvatar(chat: playlist.chat, size: 58),
                const SizedBox(width: 15),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        playlist.chat.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        tracks.isEmpty
                            ? 'Пока нет аудио'
                            : '${playlist.chat.kindLabel} · '
                                  '${tracksCount(tracks.length)} · '
                                  '${formatDuration(duration)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: AppColors.textDim,
                          fontSize: 12.5,
                        ),
                      ),
                      if (nowPlayingTitle != null) ...<Widget>[
                        const SizedBox(height: 6),
                        Row(
                          children: <Widget>[
                            Equalizer(
                              size: 11,
                              playing: playing,
                              color: AppColors.primary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                'Сейчас играет: $nowPlayingTitle',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.primary,
                                  fontSize: 11.5,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(
                  Icons.chevron_right_rounded,
                  color: AppColors.textFaint,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.onChoose});

  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 86,
              height: 86,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                color: AppColors.surfaceHigh,
                border: Border.all(color: AppColors.divider),
              ),
              child: const Icon(
                Icons.queue_music_rounded,
                size: 40,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 22),
            const Text(
              'Музыки пока нет',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              'Выберите чаты и каналы, в которых храните музыку, — '
              'приложение соберёт из них плейлисты.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textDim,
                fontSize: 13,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 22),
            SizedBox(
              width: 240,
              child: PrimaryButton(
                label: 'Выбрать чаты',
                icon: Icons.playlist_add_check_rounded,
                onPressed: onChoose,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

void _showMenu(BuildContext context, AppController controller) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      return SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  'Настройки',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            _MenuItem(
              icon: Icons.checklist_rounded,
              title: 'Изменить чаты и каналы',
              onTap: () {
                Navigator.of(sheetContext).pop();
                controller.openChatSelection();
              },
            ),
            _MenuItem(
              icon: Icons.refresh_rounded,
              title: 'Обновить все плейлисты',
              onTap: () {
                Navigator.of(sheetContext).pop();
                controller.refreshAllPlaylists();
              },
            ),
            if (controller.isDemoMode)
              _MenuItem(
                icon: Icons.login_rounded,
                title: 'Выйти из демо-режима',
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  controller.exitDemo();
                },
              )
            else
              _MenuItem(
                icon: Icons.logout_rounded,
                title: 'Выйти из аккаунта',
                danger: true,
                onTap: () async {
                  Navigator.of(sheetContext).pop();
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (dialogContext) => AlertDialog(
                      title: const Text('Выйти из аккаунта?'),
                      content: const Text(
                        'Сессия Telegram будет завершена. Плейлисты и '
                        'скачанные файлы останутся на устройстве.',
                      ),
                      actions: <Widget>[
                        TextButton(
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(false),
                          child: const Text('Отмена'),
                        ),
                        TextButton(
                          onPressed: () =>
                              Navigator.of(dialogContext).pop(true),
                          child: const Text(
                            'Выйти',
                            style: TextStyle(color: AppColors.danger),
                          ),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true) await controller.logOut();
                },
              ),
            const Divider(height: 1),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 14, 20, 18),
              child: Text(
                'TG Music · музыка хранится в ваших чатах Telegram',
                style: TextStyle(color: AppColors.textFaint, fontSize: 11.5),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.title,
    required this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final color = danger ? AppColors.danger : AppColors.text;
    return ListTile(
      leading: Icon(icon, color: danger ? AppColors.danger : AppColors.textDim),
      title: Text(title, style: TextStyle(color: color, fontSize: 14.5)),
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    );
  }
}
