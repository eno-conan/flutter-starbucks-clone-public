import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/models/admin_mfa.dart';
import '../core/services/logger_service.dart';
import 'auth_state_provider.dart';
import 'repository_providers.dart';

/// 管理者の MFA で、いま必要な操作。
///
/// 認証状態（トークンの更新・`mfaChallengeVerified` を含む）が変わったら取り直す。
///
/// 自動の再試行はしない（Riverpod 3 の既定は失敗を繰り返し再試行し、その間は読み込み中の表示が続く）。
/// 失敗はすぐ画面に出し、再読み込みのボタンで取り直す。
final adminMfaStatusProvider = FutureProvider.autoDispose<AdminMfaStatus>((ref) {
  ref.watch(authStateProvider);
  return ref.watch(adminMfaRepositoryProvider).status();
}, retry: (retryCount, error) => null);

/// MFA 画面の操作の状態。
class AdminMfaState {
  const AdminMfaState({this.enrollment, this.isSubmitting = false, this.errorMessage});

  /// 登録中の TOTP 因子（登録を始めたあとだけ）。シークレットを含むのでログに出さない。
  final TotpEnrollment? enrollment;

  /// 通信中。二重送信を防ぐ。
  final bool isSubmitting;

  /// 画面に出す失敗の文言。
  final String? errorMessage;
}

/// MFA 画面の Notifier（登録の開始と、6 桁コードの検証）。
class AdminMfaNotifier extends Notifier<AdminMfaState> {
  @override
  AdminMfaState build() => const AdminMfaState();

  static const String _retryLaterMessage = '時間をおいて、もう一度お試しください';
  static const String _invalidCodeMessage = 'コードが正しくありません。認証アプリに表示されている最新のコードを入力してください';

  /// TOTP の登録を始める（QR とシークレットを得る）。送信中は何もしない。
  Future<void> startEnroll() async {
    if (state.isSubmitting) {
      return;
    }
    state = const AdminMfaState(isSubmitting: true);
    try {
      final enrollment = await ref.read(adminMfaRepositoryProvider).startEnroll();
      LoggerService.info('管理者の MFA 登録を開始しました');
      state = AdminMfaState(enrollment: enrollment);
    } catch (error) {
      LoggerService.warn('管理者の MFA 登録の開始に失敗しました: ${error.runtimeType}');
      state = const AdminMfaState(errorMessage: _retryLaterMessage);
    }
  }

  /// 6 桁のコードを検証する。成功するとセッションが aal2 になり、状態の取り直しが走る。
  ///
  /// コードはログに出さない。
  Future<void> verify({required String factorId, required String code}) async {
    if (state.isSubmitting) {
      return;
    }
    final enrollment = state.enrollment;
    state = AdminMfaState(enrollment: enrollment, isSubmitting: true);
    try {
      await ref.read(adminMfaRepositoryProvider).verify(factorId: factorId, code: code);
      LoggerService.info('管理者の MFA 検証に成功しました');
      state = AdminMfaState(enrollment: enrollment);
      ref.invalidate(adminMfaStatusProvider);
    } on AuthException catch (error) {
      LoggerService.warn('管理者の MFA 検証に失敗しました: code=${error.code ?? error.statusCode}');
      state = AdminMfaState(enrollment: enrollment, errorMessage: _invalidCodeMessage);
    } catch (error) {
      LoggerService.warn('管理者の MFA 検証に失敗しました: ${error.runtimeType}');
      state = AdminMfaState(enrollment: enrollment, errorMessage: _retryLaterMessage);
    }
  }
}

/// MFA 画面の Provider（画面を離れたら破棄する）。
final adminMfaProvider = NotifierProvider.autoDispose<AdminMfaNotifier, AdminMfaState>(
  AdminMfaNotifier.new,
);
