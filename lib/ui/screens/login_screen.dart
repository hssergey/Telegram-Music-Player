import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/auth_state.dart';
import '../../models/proxy_config.dart';
import '../../services/app_controller.dart';
import '../../services/telegram/telegram_client.dart';
import '../../theme/app_theme.dart';
import '../widgets/app_background.dart';
import '../widgets/buttons.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late final TextEditingController _phone;
  late final TextEditingController _code;
  late final TextEditingController _password;
  late final TextEditingController _proxyHost;
  late final TextEditingController _proxyPort;
  late final TextEditingController _proxyUser;
  late final TextEditingController _proxyPass;
  late final TextEditingController _apiId;
  late final TextEditingController _apiHash;

  late bool _useProxy;
  bool _obscurePassword = true;
  String? _formError;
  int _resendCooldown = 0;
  Timer? _cooldownTimer;

  @override
  void initState() {
    super.initState();
    final controller = context.read<AppController>();
    final proxy = controller.proxy;
    _phone = TextEditingController();
    _code = TextEditingController();
    _password = TextEditingController();
    _proxyHost = TextEditingController(text: proxy.host);
    _proxyPort = TextEditingController(
      text: proxy.port > 0 ? '${proxy.port}' : '1080',
    );
    _proxyUser = TextEditingController(text: proxy.username);
    _proxyPass = TextEditingController(text: proxy.password);
    _apiId = TextEditingController(text: controller.apiId);
    _apiHash = TextEditingController(text: controller.apiHash);
    _useProxy = proxy.enabled;
  }

  @override
  void dispose() {
    _phone.dispose();
    _code.dispose();
    _password.dispose();
    _proxyHost.dispose();
    _proxyPort.dispose();
    _proxyUser.dispose();
    _proxyPass.dispose();
    _apiId.dispose();
    _apiHash.dispose();
    _cooldownTimer?.cancel();
    super.dispose();
  }

  ProxyConfig _buildProxy() {
    final port = int.tryParse(_proxyPort.text.trim()) ?? 1080;
    return ProxyConfig(
      enabled: _useProxy,
      host: _proxyHost.text.trim(),
      port: port,
      username: _proxyUser.text.trim(),
      password: _proxyPass.text,
    );
  }

  Future<void> _submitPhone(AppController controller) async {
    FocusScope.of(context).unfocus();
    setState(() => _formError = null);

    final phone = _phone.text.trim();
    if (phone.replaceAll(RegExp(r'\D'), '').length < 7) {
      setState(() => _formError = 'Введите номер телефона в формате +7 999 123-45-67');
      return;
    }
    final apiId = _apiId.text.trim();
    final apiHash = _apiHash.text.trim();
    if (int.tryParse(apiId) == null || apiId.isEmpty) {
      setState(() => _formError = 'Укажите api_id (число) с my.telegram.org');
      return;
    }
    if (apiHash.length < 16) {
      setState(() => _formError = 'Укажите корректный api_hash с my.telegram.org');
      return;
    }
    final proxy = _buildProxy();
    if (!proxy.isValid) {
      setState(() => _formError = 'Проверьте адрес и порт SOCKS5 прокси');
      return;
    }

    await controller.connect(
      phone: phone,
      apiId: apiId,
      apiHash: apiHash,
      proxy: proxy,
    );
  }

  Future<void> _submitCode(AppController controller) async {
    FocusScope.of(context).unfocus();
    final code = _code.text.trim();
    if (code.length < 3) {
      setState(() => _formError = 'Введите код из Telegram');
      return;
    }
    setState(() => _formError = null);
    await controller.submitCode(code);
  }

  Future<void> _submitPassword(AppController controller) async {
    FocusScope.of(context).unfocus();
    if (_password.text.isEmpty) {
      setState(() => _formError = 'Введите пароль');
      return;
    }
    setState(() => _formError = null);
    await controller.submitPassword(_password.text);
  }

  Future<void> _resendCode(AppController controller) async {
    if (_resendCooldown > 0) return;
    final ok = await controller.resendCode();
    if (!mounted) return;
    if (ok) {
      setState(() => _resendCooldown = 30);
      _cooldownTimer?.cancel();
      _cooldownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
        if (!mounted) {
          timer.cancel();
          return;
        }
        setState(() {
          _resendCooldown--;
          if (_resendCooldown <= 0) timer.cancel();
        });
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<AppController>();
    final step = controller.auth.step;

    return Scaffold(
      body: AppBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    const _Logo(),
                    const SizedBox(height: 28),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 250),
                      child: KeyedSubtree(
                        key: ValueKey<int>(step.index),
                        child: _buildStep(controller, step),
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (controller.error != null) ...<Widget>[
                      ErrorBanner(
                        message: controller.error!,
                        onDismiss: controller.clearError,
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (_formError != null) ...<Widget>[
                      ErrorBanner(message: _formError!),
                      const SizedBox(height: 12),
                    ],
                    if (!controller.tdlibAvailable) ...<Widget>[
                      InfoBanner(
                        message:
                            controller.tdlibError ??
                            'Библиотека TDLib не найдена. Соберите её по '
                            'инструкции в README или попробуйте демо-режим.',
                      ),
                      const SizedBox(height: 12),
                    ],
                    const SizedBox(height: 8),
                    const _Footer(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStep(AppController controller, AuthStep step) {
    switch (step) {
      case AuthStep.waitCode:
        return _buildCodeStep(controller);
      case AuthStep.waitPassword:
        return _buildPasswordStep(controller);
      case AuthStep.waitPhoneNumber:
      case AuthStep.starting:
      case AuthStep.closed:
      case AuthStep.ready:
        return _buildPhoneStep(controller);
    }
  }

  Widget _buildPhoneStep(AppController controller) {
    final connecting = controller.busy &&
        controller.connection != TelegramConnection.ready;
    return _Card(
      children: <Widget>[
        const _Heading(
          title: 'Вход в Telegram',
          subtitle:
              'Номер телефона, код и пароль двухэтапной проверки. '
              'Музыка останется в ваших чатах — приложение её не копирует '
              'на серверы.',
        ),
        const SizedBox(height: 22),
        TextField(
          controller: _phone,
          keyboardType: TextInputType.phone,
          textInputAction: TextInputAction.next,
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.allow(RegExp(r'[0-9+\-() ]')),
          ],
          decoration: const InputDecoration(
            labelText: 'Номер телефона',
            hintText: '+7 999 123-45-67',
            prefixIcon: Icon(Icons.phone_rounded, size: 20),
          ),
        ),
        const SizedBox(height: 14),
        _ProxySection(
          enabled: _useProxy,
          onChanged: (value) => setState(() => _useProxy = value),
          host: _proxyHost,
          port: _proxyPort,
          username: _proxyUser,
          password: _proxyPass,
        ),
        const SizedBox(height: 6),
        _AdvancedSection(
          apiId: _apiId,
          apiHash: _apiHash,
          initiallyExpanded: _apiId.text.trim().isEmpty,
        ),
        const SizedBox(height: 20),
        PrimaryButton(
          label: 'Получить код',
          icon: Icons.login_rounded,
          busy: controller.busy,
          onPressed: () => _submitPhone(controller),
        ),
        if (connecting ||
            controller.auth.step == AuthStep.waitPhoneNumber) ...<Widget>[
          const SizedBox(height: 12),
          _ConnectionStatus(state: controller.connection),
        ],
        const SizedBox(height: 10),
        Center(
          child: GhostButton(
            label: 'Посмотреть демо-режим',
            icon: Icons.play_circle_outline_rounded,
            onPressed: controller.busy ? null : controller.startDemo,
          ),
        ),
      ],
    );
  }

  Widget _buildCodeStep(AppController controller) {
    final info = controller.auth;
    return _Card(
      children: <Widget>[
        _Heading(
          title: 'Код подтверждения',
          subtitle: info.phoneNumber != null && info.phoneNumber!.isNotEmpty
              ? 'Код отправлен в Telegram на номер ${info.phoneNumber}.'
              : 'Введите код, который Telegram прислал в чат с сервисными '
                    'сообщениями.',
        ),
        const SizedBox(height: 24),
        TextField(
          controller: _code,
          autofocus: true,
          keyboardType: TextInputType.number,
          textAlign: TextAlign.center,
          maxLength: info.codeLength,
          inputFormatters: <TextInputFormatter>[
            FilteringTextInputFormatter.digitsOnly,
          ],
          onSubmitted: (_) => _submitCode(controller),
          style: const TextStyle(
            fontSize: 26,
            fontWeight: FontWeight.w700,
            letterSpacing: 10,
          ),
          decoration: const InputDecoration(
            counterText: '',
            hintText: '•••••',
            hintStyle: TextStyle(
              letterSpacing: 10,
              color: AppColors.textFaint,
            ),
          ),
        ),
        const SizedBox(height: 20),
        PrimaryButton(
          label: 'Подтвердить',
          icon: Icons.arrow_forward_rounded,
          busy: controller.busy,
          onPressed: () => _submitCode(controller),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: <Widget>[
            GhostButton(
              label: 'Изменить номер',
              icon: Icons.edit_outlined,
              onPressed: controller.busy
                  ? null
                  : () => controller.restartAuthorization(),
            ),
            GhostButton(
              label: _resendCooldown > 0
                  ? 'Повторно через $_resendCooldown с'
                  : 'Отправить ещё раз',
              icon: Icons.refresh_rounded,
              onPressed: controller.busy || _resendCooldown > 0
                  ? null
                  : () => _resendCode(controller),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildPasswordStep(AppController controller) {
    return _Card(
      children: <Widget>[
        const _Heading(
          title: 'Двухэтапная проверка',
          subtitle:
              'Введите пароль, который вы установили в настройках Telegram.',
        ),
        if (controller.auth.passwordHint != null &&
            controller.auth.passwordHint!.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            'Подсказка: ${controller.auth.passwordHint}',
            style: const TextStyle(color: AppColors.textDim, fontSize: 13),
          ),
        ],
        const SizedBox(height: 24),
        TextField(
          controller: _password,
          autofocus: true,
          obscureText: _obscurePassword,
          onSubmitted: (_) => _submitPassword(controller),
          decoration: InputDecoration(
            labelText: 'Пароль',
            prefixIcon: const Icon(Icons.lock_outline_rounded, size: 20),
            suffixIcon: IconButton(
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_outlined
                    : Icons.visibility_off_outlined,
                size: 20,
              ),
            ),
          ),
        ),
        const SizedBox(height: 20),
        PrimaryButton(
          label: 'Войти',
          icon: Icons.lock_open_rounded,
          busy: controller.busy,
          onPressed: () => _submitPassword(controller),
        ),
        const SizedBox(height: 8),
        Center(
          child: GhostButton(
            label: 'Изменить номер',
            icon: Icons.edit_outlined,
            onPressed: controller.busy
                ? null
                : () => controller.restartAuthorization(),
          ),
        ),
      ],
    );
  }
}

class _Logo extends StatelessWidget {
  const _Logo();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: <Widget>[
        Container(
          width: 78,
          height: 78,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: <Color>[AppColors.primary, AppColors.pink],
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: AppColors.primaryDeep.withValues(alpha: 0.5),
                blurRadius: 36,
                offset: const Offset(0, 12),
              ),
            ],
          ),
          child: const Icon(
            Icons.graphic_eq_rounded,
            color: Color(0xFF160B2B),
            size: 42,
          ),
        ),
        const SizedBox(height: 18),
        Text(
          'TG Music',
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -0.5,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Ваша музыка в Telegram',
          style: TextStyle(color: AppColors.textDim, fontSize: 14),
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: AppColors.surface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: AppColors.divider),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x33000000),
            blurRadius: 40,
            offset: Offset(0, 20),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          title,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: const TextStyle(
            color: AppColors.textDim,
            fontSize: 13.5,
            height: 1.45,
          ),
        ),
      ],
    );
  }
}

class _ProxySection extends StatelessWidget {
  const _ProxySection({
    required this.enabled,
    required this.onChanged,
    required this.host,
    required this.port,
    required this.username,
    required this.password,
  });

  final bool enabled;
  final ValueChanged<bool> onChanged;
  final TextEditingController host;
  final TextEditingController port;
  final TextEditingController username;
  final TextEditingController password;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceHigh.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.divider),
      ),
      padding: const EdgeInsets.fromLTRB(6, 2, 12, 10),
      child: Column(
        children: <Widget>[
          SwitchListTile.adaptive(
            value: enabled,
            onChanged: onChanged,
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10),
            title: const Text(
              'SOCKS5 прокси',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
            subtitle: const Text(
              'Например, если Telegram недоступен напрямую',
              style: TextStyle(fontSize: 12, color: AppColors.textFaint),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            child: enabled
                ? Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Column(
                      children: <Widget>[
                        Row(
                          children: <Widget>[
                            Expanded(
                              flex: 3,
                              child: TextField(
                                controller: host,
                                decoration: const InputDecoration(
                                  labelText: 'Хост',
                                  hintText: '127.0.0.1',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              flex: 2,
                              child: TextField(
                                controller: port,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Порт',
                                  hintText: '1080',
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: <Widget>[
                            Expanded(
                              child: TextField(
                                controller: username,
                                decoration: const InputDecoration(
                                  labelText: 'Логин (необязательно)',
                                  isDense: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextField(
                                controller: password,
                                obscureText: true,
                                decoration: const InputDecoration(
                                  labelText: 'Пароль (необязательно)',
                                  isDense: true,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  )
                : const SizedBox.shrink(),
          ),
        ],
      ),
    );
  }
}

class _AdvancedSection extends StatelessWidget {
  const _AdvancedSection({
    required this.apiId,
    required this.apiHash,
    required this.initiallyExpanded,
  });

  final TextEditingController apiId;
  final TextEditingController apiHash;
  final bool initiallyExpanded;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        initiallyExpanded: initiallyExpanded,
        tilePadding: const EdgeInsets.symmetric(horizontal: 4),
        childrenPadding: const EdgeInsets.only(bottom: 8),
        leading: const Icon(Icons.settings_outlined, size: 20),
        title: const Text(
          'API ID и API Hash',
          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
        subtitle: const Text(
          'Обязательно: создайте приложение на my.telegram.org',
          style: TextStyle(fontSize: 12, color: AppColors.textFaint),
        ),
        children: <Widget>[
          const Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                'Откройте my.telegram.org → API development tools, создайте '
                'приложение и вставьте api_id и api_hash сюда.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: AppColors.textDim,
                  height: 1.4,
                ),
              ),
            ),
          ),
          Row(
            children: <Widget>[
              Expanded(
                child: TextField(
                  controller: apiId,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'api_id',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 2,
                child: TextField(
                  controller: apiHash,
                  decoration: const InputDecoration(
                    labelText: 'api_hash',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ConnectionStatus extends StatelessWidget {
  const _ConnectionStatus({required this.state});

  final TelegramConnection state;

  @override
  Widget build(BuildContext context) {
    final (label, color) = switch (state) {
      TelegramConnection.ready => ('Соединение с Telegram установлено', AppColors.success),
      TelegramConnection.connectingToProxy => (
        'Подключаемся через прокси…',
        AppColors.primary,
      ),
      TelegramConnection.waitingForNetwork => (
        'Ожидаем сеть…',
        AppColors.warning,
      ),
      TelegramConnection.updating => ('Обновляем данные…', AppColors.primary),
      TelegramConnection.offline => ('Нет соединения', AppColors.danger),
      TelegramConnection.connecting => ('Подключаемся…', AppColors.primary),
    };
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: <Widget>[
        if (state == TelegramConnection.ready)
          const Icon(Icons.check_circle_rounded, size: 15, color: AppColors.success)
        else
          SizedBox(
            width: 12,
            height: 12,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: color,
            ),
          ),
        const SizedBox(width: 10),
        Text(
          label,
          style: TextStyle(color: color, fontSize: 12.5),
        ),
      ],
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer();

  @override
  Widget build(BuildContext context) {
    return const Text(
      'Данные аккаунта хранятся только на этом устройстве. '
      'Музыка остаётся в Telegram.',
      textAlign: TextAlign.center,
      style: TextStyle(color: AppColors.textFaint, fontSize: 11.5, height: 1.4),
    );
  }
}
