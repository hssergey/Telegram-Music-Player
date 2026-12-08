import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/chat.dart';
import '../../services/app_controller.dart';
import '../../theme/app_theme.dart';
import '../../utils/format.dart';
import '../widgets/app_background.dart';
import '../widgets/avatars.dart';
import '../widgets/buttons.dart';
import '../widgets/fast_scrollbar.dart';

class ChatSelectionScreen extends StatefulWidget {
  const ChatSelectionScreen({super.key});

  @override
  State<ChatSelectionScreen> createState() => _ChatSelectionScreenState();
}

class _ChatSelectionScreenState extends State<ChatSelectionScreen> {
  final Set<int> _selected = <int>{};
  final TextEditingController _search = TextEditingController();
  final ScrollController _chatScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _selected.addAll(context.read<AppController>().selectedChatIds);
  }

  @override
  void dispose() {
    _search.dispose();
    _chatScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final canGoBack = controller.selectedChatIds.isNotEmpty;

    return PopScope(
      // On the first run there is nowhere to go back to, so let Android close
      // the app. When editing an existing selection, back returns to the library.
      canPop: controller.selectedChatIds.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) controller.cancelChatSelection();
      },
      child: Scaffold(
        body: AppBackground(
          child: SafeArea(
            child: Stack(
              children: <Widget>[
                Column(
                  children: <Widget>[
                    _Header(
                      canGoBack: canGoBack,
                      onBack: controller.cancelChatSelection,
                    ),
                    Expanded(child: _buildBody(controller)),
                    _BottomBar(
                      selectedCount: _selected.length,
                      busy: controller.busy,
                      onContinue: _selected.isEmpty || controller.scanning
                          ? null
                          : () => controller.applyChatSelection(
                              Set<int>.of(_selected),
                            ),
                      hasExisting: controller.selectedChatIds.isNotEmpty,
                    ),
                  ],
                ),
                if (controller.scanning)
                  _ScanOverlay(status: controller.scanStatus),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(AppController controller) {
    final query = _search.text.trim().toLowerCase();
    final chats = controller.availableChats
        .where((chat) {
          if (query.isEmpty) return true;
          return chat.title.toLowerCase().contains(query);
        })
        .toList(growable: false);

    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          child: Column(
            children: <Widget>[
              if (controller.isDemoMode) ...<Widget>[
                const InfoBanner(
                  icon: Icons.science_outlined,
                  color: AppColors.primary,
                  message:
                      'Демо-режим: чаты и треки вымышленные, звук — '
                      'сгенерированные мелодии.',
                ),
                const SizedBox(height: 12),
              ],
              if (controller.error != null) ...<Widget>[
                ErrorBanner(
                  message: controller.error!,
                  onDismiss: controller.clearError,
                ),
                const SizedBox(height: 12),
              ],
              TextField(
                controller: _search,
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(
                  hintText: 'Найти чат или канал',
                  prefixIcon: Icon(Icons.search_rounded, size: 20),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: controller.availableChats.isEmpty
              ? _EmptyChats(
                  busy: controller.busy,
                  onReload: controller.reloadChats,
                )
              : chats.isEmpty
              ? const Center(
                  child: Text(
                    'Ничего не найдено',
                    style: TextStyle(color: AppColors.textDim),
                  ),
                )
              : FastScrollbar(
                  controller: _chatScroll,
                  child: ListView.builder(
                    controller: _chatScroll,
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                    itemCount: chats.length,
                    itemBuilder: (context, index) {
                      final chat = chats[index];
                      return _ChatTile(
                        chat: chat,
                        selected: _selected.contains(chat.id),
                        onChanged: (value) {
                          setState(() {
                            if (value) {
                              _selected.add(chat.id);
                            } else {
                              _selected.remove(chat.id);
                            }
                          });
                        },
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({required this.canGoBack, required this.onBack});

  final bool canGoBack;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 14, 20, 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (canGoBack)
            IconButton(
              onPressed: onBack,
              tooltip: 'Назад',
              icon: const Icon(Icons.arrow_back_rounded),
            )
          else
            const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  'Выберите чаты/каналы для хранения музыки',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                    letterSpacing: -0.3,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Мы просканируем историю выбранных чатов, соберём все '
                  'аудиофайлы в плейлисты и сохраним их список на устройстве.',
                  style: TextStyle(
                    color: AppColors.textDim,
                    fontSize: 13,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ChatTile extends StatelessWidget {
  const _ChatTile({
    required this.chat,
    required this.selected,
    required this.onChanged,
  });

  final TgChat chat;
  final bool selected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: selected
            ? AppColors.primary.withValues(alpha: 0.10)
            : AppColors.surface.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: () => onChanged(!selected),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: selected
                    ? AppColors.primary.withValues(alpha: 0.55)
                    : AppColors.divider,
              ),
            ),
            child: Row(
              children: <Widget>[
                ChatAvatar(chat: chat, size: 46),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        chat.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        chat.kindLabel,
                        style: const TextStyle(
                          color: AppColors.textFaint,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                Checkbox(
                  value: selected,
                  onChanged: (value) => onChanged(value ?? false),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({
    required this.selectedCount,
    required this.busy,
    required this.onContinue,
    required this.hasExisting,
  });

  final int selectedCount;
  final bool busy;
  final VoidCallback? onContinue;
  final bool hasExisting;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
      decoration: const BoxDecoration(
        color: Color(0xF00D0A14),
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  selectedCount == 0
                      ? 'Ничего не выбрано'
                      : 'Выбрано: ${chatsCount(selectedCount)}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  hasExisting
                      ? 'Уже выбранные чаты отмечены галочкой'
                      : 'Можно выбрать несколько',
                  style: const TextStyle(
                    color: AppColors.textFaint,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          SizedBox(
            width: 190,
            child: PrimaryButton(
              label: 'Продолжить',
              icon: Icons.arrow_forward_rounded,
              busy: busy,
              onPressed: onContinue,
            ),
          ),
        ],
      ),
    );
  }
}

class _ScanOverlay extends StatelessWidget {
  const _ScanOverlay({required this.status});

  final ScanStatus? status;

  @override
  Widget build(BuildContext context) {
    final current = status;
    return Positioned.fill(
      child: ColoredBox(
        color: const Color(0xCC07050C),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Container(
              margin: const EdgeInsets.all(24),
              padding: const EdgeInsets.all(26),
              decoration: BoxDecoration(
                color: AppColors.surfaceHigh,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppColors.divider),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          gradient: const LinearGradient(
                            colors: <Color>[AppColors.primary, AppColors.pink],
                          ),
                        ),
                        child: const Icon(
                          Icons.manage_search_rounded,
                          color: Color(0xFF160B2B),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Text(
                          current == null
                              ? 'Сканируем чаты…'
                              : 'Сканируем «${current.chatTitle}»',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 16,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 20),
                  LinearProgressIndicator(
                    minHeight: 4,
                    value: current == null || current.total <= 1
                        ? null
                        : (current.index + 0.35) / current.total,
                  ),
                  const SizedBox(height: 16),
                  if (current != null) ...<Widget>[
                    Text(
                      'Чат ${current.index + 1} из ${current.total} · '
                      'найдено ${tracksCount(current.foundTracks)}',
                      style: const TextStyle(
                        color: AppColors.text,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Просмотрено сообщений: ${current.scannedMessages}',
                      style: const TextStyle(
                        color: AppColors.textDim,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const Text(
                    'Читаем историю сообщений и собираем аудиофайлы. '
                    'В больших чатах это может занять несколько минут.',
                    style: TextStyle(
                      color: AppColors.textFaint,
                      fontSize: 12,
                      height: 1.45,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyChats extends StatelessWidget {
  const _EmptyChats({required this.busy, required this.onReload});

  final bool busy;
  final Future<void> Function() onReload;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(
            Icons.forum_outlined,
            size: 46,
            color: AppColors.textFaint,
          ),
          const SizedBox(height: 12),
          const Text(
            'Список чатов пока пуст',
            style: TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          const Text(
            'Проверьте соединение и попробуйте ещё раз',
            style: TextStyle(color: AppColors.textDim, fontSize: 12.5),
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: 180,
            child: PrimaryButton(
              label: 'Обновить',
              icon: Icons.refresh_rounded,
              busy: busy,
              onPressed: () => onReload(),
            ),
          ),
        ],
      ),
    );
  }
}
