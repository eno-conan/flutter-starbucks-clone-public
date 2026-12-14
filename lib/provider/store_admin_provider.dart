import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/services/logger_service.dart';
import 'auth_state_provider.dart';
import 'repository_providers.dart';

/// 管理者（`app_metadata.role == 'store_admin'`）かどうか。
///
/// `userMetadata` はユーザー自身が書き換えられるため見ない。ここでの判定は画面の出し分けだけで、
/// 本当の防御は Edge Function `createStoreAccount` 側（`auth.getUser` と `app_metadata.role`）。
/// 管理者は `store_profiles` の行を持たない（店舗の注文は見えない）。
final isStoreAdminProvider = Provider<bool>((ref) {
  return isStoreAdminUser(ref.watch(authStateProvider).value);
});

/// [user] が管理者か。`app_metadata.role` だけを見る（`userMetadata` は見ない）。
bool isStoreAdminUser(User? user) => user?.appMetadata['role'] == storeAdminRole;

/// 管理者を表す `app_metadata.role` の値。
const String storeAdminRole = 'store_admin';

/// 店舗アカウント作成フォームの状態。
class CreateStoreAccountState {
  const CreateStoreAccountState({
    this.isSubmitting = false,
    this.errorMessage,
    this.succeeded = false,
    this.needsDuplicateConfirm = false,
  });

  /// 送信中。二重送信を防ぐ。
  final bool isSubmitting;

  /// 画面に出す失敗の文言。
  final String? errorMessage;

  /// 作成できた。
  final bool succeeded;

  /// その店舗番号に既存アカウントがあり、確認が要る（何も作っていない）。
  final bool needsDuplicateConfirm;
}

/// 店舗アカウント作成フォームの Notifier。
class CreateStoreAccountNotifier extends Notifier<CreateStoreAccountState> {
  @override
  CreateStoreAccountState build() => const CreateStoreAccountState();

  /// 店舗アカウントを作る。送信中は何もしない。
  ///
  /// メール・パスワードはログに出さない。
  Future<void> submit({
    required String email,
    required String storeNumber,
    required String password,
    bool confirmDuplicate = false,
  }) async {
    if (state.isSubmitting) {
      return;
    }
    state = const CreateStoreAccountState(isSubmitting: true);
    try {
      await ref
          .read(storeAccountAdminRepositoryProvider)
          .createStoreAccount(
            email: email,
            storeNumber: storeNumber,
            password: password,
            confirmDuplicate: confirmDuplicate,
          );
      LoggerService.info('店舗アカウントを作成しました');
      state = const CreateStoreAccountState(succeeded: true);
    } on FunctionException catch (error) {
      LoggerService.warn('店舗アカウントの作成に失敗しました: status=${error.status}');
      final serverError = _errorCode(error.details);
      if (error.status == 409 && serverError == 'Store already has account') {
        state = const CreateStoreAccountState(needsDuplicateConfirm: true);
        return;
      }
      state = CreateStoreAccountState(errorMessage: messageFor(error.status, serverError));
    } catch (error) {
      LoggerService.warn('店舗アカウントの作成に失敗しました: ${error.runtimeType}');
      state = const CreateStoreAccountState(errorMessage: _retryLaterMessage);
    }
  }

  /// 重複確認で「やめる」を選んだとき。何も作らず、確認の状態だけを戻す。
  void cancelDuplicateConfirm() {
    state = const CreateStoreAccountState();
  }

  /// 成功の表示を済ませたあとに、状態を戻す。
  void acknowledgeSuccess() {
    state = const CreateStoreAccountState();
  }

  static const String _retryLaterMessage = '時間をおいて、もう一度お試しください';

  /// `FunctionException` の `status` と本文の `error` を、画面の文言に変える。
  static String messageFor(int status, String? serverError) {
    switch (status) {
      case 400:
        return serverError == 'Unknown store' ? '店舗番号が見つかりません' : '入力内容を確認してください';
      case 401:
        return 'ログインし直してください';
      case 403:
        return serverError == 'MFA required' ? '認証アプリでの確認が必要です' : '権限がありません';
      case 409:
        return serverError == 'Email already exists' ? 'このメールアドレスは登録済みです' : _retryLaterMessage;
      case 429:
        return 'しばらく待ってから、もう一度お試しください';
      default:
        return _retryLaterMessage;
    }
  }

  static String? _errorCode(Object? details) {
    if (details is Map) {
      final value = details['error'];
      return value is String ? value : null;
    }
    return null;
  }
}

/// 店舗アカウント作成フォームの Provider（画面を離れたら破棄する）。
final createStoreAccountProvider =
    NotifierProvider.autoDispose<CreateStoreAccountNotifier, CreateStoreAccountState>(
      CreateStoreAccountNotifier.new,
    );
