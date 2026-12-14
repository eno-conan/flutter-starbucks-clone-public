/// 管理者の MFA（TOTP）で、いま必要な操作。
enum AdminMfaRequirement {
  /// すでに MFA を済ませたセッション（aal2）。
  satisfied,

  /// 認証アプリの登録がまだ（因子が無い）。
  needsEnroll,

  /// 登録済み。6 桁のコードで検証すれば aal2 になる。
  needsVerify,
}

/// [AdminMfaRequirement] と、検証に使う因子 ID。
class AdminMfaStatus {
  const AdminMfaStatus(this.requirement, {this.factorId});

  final AdminMfaRequirement requirement;

  /// [AdminMfaRequirement.needsVerify] のときの、検証済みの TOTP 因子 ID。
  final String? factorId;
}

/// 登録中の TOTP 因子。認証アプリへ渡す情報を持つ。
///
/// [secret]・[uri] は認証アプリを再現できる秘密情報。ログに出さない。
class TotpEnrollment {
  const TotpEnrollment({required this.factorId, required this.secret, required this.uri});

  final String factorId;

  /// 認証アプリに手入力するシークレット（QR を読めない端末向け）。
  final String secret;

  /// `otpauth://` の URI。QR の中身で、認証アプリを開くリンクにもなる。
  final String uri;
}
