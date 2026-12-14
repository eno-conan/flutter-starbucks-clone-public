import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/services/logger_service.dart';
import '../../../provider/passkey_state_provider.dart';
import '../../../provider/service_providers.dart';
import '../../../services/passkey_auth_service.dart';
import 'app_dialog.dart';

/// ログイン後にパスキーの作成を提案する
///
/// ログイン手段（メールアドレス・パスワード / Google / パスキー）に依存しない
/// 1箇所の導線として、ホーム画面へ着地したあとに呼び出す。
/// Google 認証は外部ブラウザを経由してコールバックを app.dart が処理するため、
/// ログイン画面側には提案の機会がない。
///
/// 判定は安い順に行い、サーバへの往復を伴う一覧取得は最後に置く。
/// 1. この端末でパスキーが使えるか
/// 2. 直近で断られていないか（提案の間隔は PasskeyPromptPolicy が持つ）
/// 3. まだ1つも登録していないか
///
/// `ref` から取り出すものは await の前にすべて捕まえておく。
/// 非同期処理のあとに `ref` を触ると、その間に画面が破棄されていた場合に
/// 「Using ref when a widget is about to or has been unmounted」で落ちる。
Future<void> maybePromptPasskeyRegistration(BuildContext context, WidgetRef ref) async {
  final passkeyState = ref.read(passkeyStateProvider);
  final passkeyNotifier = ref.read(passkeyStateProvider.notifier);
  final passkeyAuthService = ref.read(passkeyAuthServiceProvider);
  final policy = ref.read(passkeyPromptPolicyProvider);

  if (!await _canUsePasskey(passkeyState, passkeyNotifier)) {
    return;
  }
  if (!await policy.tryStartPrompt()) {
    return;
  }

  try {
    final registered = await passkeyAuthService.list();
    if (registered.isNotEmpty) {
      return;
    }
  } on PasskeyException catch (error) {
    // 一覧取得の失敗では中断せず、登録の提案自体は継続する。
    // ここで return すると「ログインしても何も起きない」状態になり、
    // 利用者にもログにも手がかりが残らないため（実際に調査が難航した）。
    // 既に登録済みだった場合は登録実行時に検出され、その旨が表示される。
    LoggerService.warn('パスキー一覧を取得できませんでした。登録の提案は継続します', error);
  }

  if (!context.mounted) {
    return;
  }

  final accepted = await showAppConfirmDialog(
    context,
    title: 'パスキーを作成しますか？',
    message: '次回から指紋・顔認証でログインできるようになります。\nパスワードを端末に保存する必要はありません。',
    confirmLabel: '作成する',
    cancelLabel: '後で',
  );

  // ダイアログ外をタップして閉じた場合（accepted が null）も断りとして扱う
  if (!(accepted ?? false)) {
    await policy.recordDeclined();
    return;
  }

  try {
    await passkeyNotifier.register();
    await policy.clearSnooze();
    if (!context.mounted) {
      return;
    }
    _showSnackBar(context, 'パスキーを作成しました');
  } on PasskeyException catch (error) {
    if (error.isCancelled) {
      // OS のパスキー UI を閉じたのも「今は作らない」という意思表示
      await policy.recordDeclined();
      return;
    }
    // 失敗は利用者の意思ではないため、スヌーズには数えず次の起動で再び提案する
    if (!context.mounted) {
      return;
    }
    _showSnackBar(context, error.userMessage);
  }
}

/// この端末でパスキーが使えるか
///
/// セッション復元でホーム画面へ直接着地した場合はログイン画面での判定を
/// 経ていないため、未判定ならここで判定する。
Future<bool> _canUsePasskey(PasskeyState state, PasskeyNotifier notifier) async {
  if (state.hasCheckedAvailability) {
    return state.isAvailable;
  }
  try {
    final isAvailable = await notifier.checkAvailability();
    return isAvailable;
  } catch (error) {
    LoggerService.warn('パスキーの利用可否を判定できませんでした', error);
    return false;
  }
}

void _showSnackBar(BuildContext context, String message) {
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 3)));
}
