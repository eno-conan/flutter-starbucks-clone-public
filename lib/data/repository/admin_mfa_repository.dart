import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/models/admin_mfa.dart';

/// 管理者の MFA（TOTP）の登録と検証。
///
/// `supabase.auth.mfa` の薄い包み。管理者かどうかの判定はここではしない。
/// 本当の防御は Edge Function `createStoreAccount` 側（JWT の `aal` が `aal2` か）。
class AdminMfaRepository {
  AdminMfaRepository(this._supabase);

  final SupabaseClient _supabase;

  /// 認証アプリの表示名に出す、アプリ名。
  static const String issuer = 'Starbucks Clone';

  /// いま必要な操作を調べる。通信はしない（端末のセッションだけを読む）。
  ///
  /// `mfa.listFactors()` は先にトークンをリフレッシュする。この関数は認証状態の更新で再実行されるため、
  /// そこで呼ぶと tokenRefreshed → 再実行 → リフレッシュ…と連鎖し、`/token` が 429 になる。
  /// 因子はログイン時に取得したセッションのユーザーから読む。
  Future<AdminMfaStatus> status() async {
    final level = _supabase.auth.mfa.getAuthenticatorAssuranceLevel();
    if (level.currentLevel == AuthenticatorAssuranceLevels.aal2) {
      return const AdminMfaStatus(AdminMfaRequirement.satisfied);
    }
    // 検証済みの TOTP 因子だけ（gotrue の listFactors と同じ絞り込み）。未検証は登録の途中なので数えない
    final totp = (_supabase.auth.currentUser?.factors ?? const <Factor>[])
        .where(
          (factor) =>
              factor.factorType == FactorType.totp && factor.status == FactorStatus.verified,
        )
        .toList();
    if (totp.isEmpty) {
      return const AdminMfaStatus(AdminMfaRequirement.needsEnroll);
    }
    return AdminMfaStatus(AdminMfaRequirement.needsVerify, factorId: totp.first.id);
  }

  /// TOTP の登録を始める。
  ///
  /// 途中でやめた未検証の因子が残っていると登録し直せないことがあるため、先に消す。
  Future<TotpEnrollment> startEnroll() async {
    final factors = await _supabase.auth.mfa.listFactors();
    for (final factor in factors.all) {
      if (factor.factorType == FactorType.totp && factor.status != FactorStatus.verified) {
        await _supabase.auth.mfa.unenroll(factor.id);
      }
    }
    final response = await _supabase.auth.mfa.enroll(issuer: issuer);
    final totp = response.totp;
    if (totp == null) {
      throw StateError('TOTP の登録情報が返りませんでした');
    }
    return TotpEnrollment(factorId: response.id, secret: totp.secret, uri: totp.uri);
  }

  /// 6 桁のコードを検証する。成功するとセッションが aal2 になる。
  ///
  /// コードが違うときは [AuthException] が投げられる。
  Future<void> verify({required String factorId, required String code}) async {
    await _supabase.auth.mfa.challengeAndVerify(factorId: factorId, code: code);
  }
}
