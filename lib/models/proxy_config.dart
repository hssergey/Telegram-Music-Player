/// SOCKS5 proxy settings, entered on the login screen.
class ProxyConfig {
  const ProxyConfig({
    this.enabled = false,
    this.host = '',
    this.port = 1080,
    this.username = '',
    this.password = '',
  });

  final bool enabled;
  final String host;
  final int port;
  final String username;
  final String password;

  bool get isValid =>
      !enabled ||
      (host.trim().isNotEmpty && port > 0 && port <= 65535);

  ProxyConfig copyWith({
    bool? enabled,
    String? host,
    int? port,
    String? username,
    String? password,
  }) => ProxyConfig(
    enabled: enabled ?? this.enabled,
    host: host ?? this.host,
    port: port ?? this.port,
    username: username ?? this.username,
    password: password ?? this.password,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'enabled': enabled,
    'host': host,
    'port': port,
    'username': username,
    'password': password,
  };

  factory ProxyConfig.fromJson(Map<String, dynamic> json) => ProxyConfig(
    enabled: json['enabled'] as bool? ?? false,
    host: json['host'] as String? ?? '',
    port: (json['port'] as num?)?.toInt() ?? 1080,
    username: json['username'] as String? ?? '',
    password: json['password'] as String? ?? '',
  );
}
