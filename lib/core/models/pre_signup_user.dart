/// トークンで引いた仮会員情報（RPC `get_pre_signup_user_by_token` の戻り）
///
/// id・token・createdAt はクライアントに返されない。
class PreSignupUser {
  PreSignupUser({required this.email, required this.expiresAt});

  factory PreSignupUser.fromJson(Map<String, dynamic> json) {
    return PreSignupUser(
      email: json['email'] as String,
      expiresAt: DateTime.parse(json['expires_at'] as String),
    );
  }
  final String email;
  final DateTime expiresAt;
}
