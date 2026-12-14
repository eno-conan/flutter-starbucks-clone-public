/// 本登録でサーバー（Edge Function `completeSignup`）に渡す会員情報
///
/// `user_profile_details` と `user_mail_settings` の内容。`user_id` は含めない
/// （サーバーが作ったアカウントの ID を使う）。
class SignupMemberInfo {
  const SignupMemberInfo({
    required this.birthday,
    required this.sex,
    required this.teleNum,
    required this.postalCode,
    required this.prefectureId,
    required this.isSendRelatedRewards,
    required this.isSendAdvanceProductAnnounce,
    required this.isHtmlMail,
    this.address1,
    this.address2,
  });

  /// 生年月日（YYYY-MM-DD）
  final String birthday;

  /// 性別（未選択 = 0 / 男性 = 1 / 女性 = 2 / その他 = 3）
  final int sex;
  final String teleNum;
  final String postalCode;
  final int prefectureId;
  final String? address1;
  final String? address2;
  final bool isSendRelatedRewards;
  final bool isSendAdvanceProductAnnounce;
  final bool isHtmlMail;

  /// `completeSignup` のリクエスト本文のうち、会員情報の部分
  Map<String, dynamic> toJson() {
    return {
      'profile': {
        'birthday': birthday,
        'sex': sex,
        'teleNum': teleNum,
        'postalCode': postalCode,
        'prefectureId': prefectureId,
        'address1': address1,
        'address2': address2,
      },
      'mailSettings': {
        'isSendRelatedRewards': isSendRelatedRewards,
        'isSendAdvanceProductAnnounce': isSendAdvanceProductAnnounce,
        'isHtmlMail': isHtmlMail,
      },
    };
  }
}
