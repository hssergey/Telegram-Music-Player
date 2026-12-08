/// Where the user currently is in the TDLib authorization flow.
enum AuthStep {
  starting,
  waitPhoneNumber,
  waitCode,
  waitPassword,
  ready,
  closed,
}

class AuthState {
  const AuthState({
    required this.step,
    this.phoneNumber,
    this.codeLength,
    this.passwordHint,
    this.error,
  });

  final AuthStep step;

  /// Phone number TDLib is asking the code for (masked by Telegram).
  final String? phoneNumber;

  /// Number of digits in the login code, when known.
  final int? codeLength;

  /// Hint for the two-step verification password, when known.
  final String? passwordHint;

  /// Human readable error, e.g. when authorization state becomes `closed`.
  final String? error;

  bool get isReady => step == AuthStep.ready;

  static const AuthState starting = AuthState(step: AuthStep.starting);
  static const AuthState ready = AuthState(step: AuthStep.ready);
  static const AuthState closed = AuthState(step: AuthStep.closed);
}
