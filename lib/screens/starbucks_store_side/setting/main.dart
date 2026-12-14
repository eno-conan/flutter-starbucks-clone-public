import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../app/launcher.dart';
import '../../../constants/design_tokens.g.dart';
import '../../../constants/my_colors.dart';
import '../../../core/services/logger_service.dart';
import '../../../provider/auth_state_provider.dart';
import '../../../provider/service_providers.dart';
import '../../../provider/store_admin_provider.dart';
import '../../../shared/widgets/dialogs/app_dialog.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';

/// 店舗側の設定画面。
///
/// 利用者側の設定画面（`starbucks_user_side/setting`）とは独立している。
/// パスキーの登録・管理と、ログアウトを持つ。
///
/// 店舗アカウントは、パスキーを登録する入口がホーム画面（利用者側）に届かないため、
/// ここから登録する。パスキーの設定画面は、利用者側のものをそのまま使う。
class StoreSideSetting extends ConsumerStatefulWidget {
  const StoreSideSetting({super.key});

  static String routeName = '/starbucks_store_side_setting';

  /// パスキー設定画面（利用者側の `PasskeySetting` を、店舗側のパスで開く）。
  static String passkeyRouteName = '/starbucks_store_side_setting/passkey';

  /// 店舗アカウントの追加画面（管理者専用）。
  static String createStoreAccountRouteName = '/starbucks_store_side_setting/create_store_account';

  @override
  ConsumerState<StoreSideSetting> createState() => _StoreSideSettingState();
}

class _StoreSideSettingState extends ConsumerState<StoreSideSetting> {
  /// ログアウト処理中か。
  ///
  /// サインアウトすると認証状態が先に空になり、メールアドレスが「-」に変わってから
  /// ランチャー画面へ遷移する。その途中の画面を見せないため、処理中は画面全体をローディングにする。
  bool _isLoggingOut = false;

  @override
  Widget build(BuildContext context) {
    if (_isLoggingOut) {
      return const _LoggingOutScreen();
    }

    final email = ref.watch(authStateProvider).value?.email;
    final isAdmin = ref.watch(isStoreAdminProvider);

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0, //背景色が灰色になるのを防ぐオプション
        backgroundColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new),
          tooltip: '戻る',
          onPressed: () => context.pop(),
        ),
        title: const MyCustomText(text: '設定', fontSize: 20),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          children: [
            const MyCustomText(
              text: 'ログインアカウント',
              fontWeight: FontWeight.bold,
              textColor: DesignTokens.colorSemanticTextSecondary,
            ),
            const SizedBox(height: 10),
            MyCustomText(text: email ?? '-', softwrap: true),
            const SizedBox(height: 20),
            const Divider(height: 1),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const MyCustomText(text: 'パスキー'),
              subtitle: const MyCustomText(
                text: 'この端末の画面ロックで、パスワードなしにログインできます',
                fontSize: 12,
                textColor: DesignTokens.colorSemanticTextSecondary,
                softwrap: true,
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => context.push(StoreSideSetting.passkeyRouteName),
            ),
            const Divider(height: 1),
            // 管理者だけに出す（見た目の制御。本当の防御は Edge Function 側）
            if (isAdmin) ...[
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: const MyCustomText(text: '店舗アカウントを追加'),
                subtitle: const MyCustomText(
                  text: 'メール・店舗番号・初期パスワードを入れて、店舗のアカウントを作ります',
                  fontSize: 12,
                  textColor: DesignTokens.colorSemanticTextSecondary,
                  softwrap: true,
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => context.push(StoreSideSetting.createStoreAccountRouteName),
              ),
              const Divider(height: 1),
            ],
            const SizedBox(height: 30),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton(
                onPressed: _confirmAndLogOut,
                style: OutlinedButton.styleFrom(
                  foregroundColor: DesignTokens.colorSemanticActionPrimary,
                  side: const BorderSide(color: DesignTokens.colorSemanticActionPrimary),
                  padding: const EdgeInsets.symmetric(horizontal: 25),
                  minimumSize: const Size(0, 48),
                ),
                child: const MyCustomText(
                  text: 'ログアウト',
                  fontWeight: FontWeight.w500,
                  textColor: DesignTokens.colorSemanticActionPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 確認してからログアウトし、ランチャー画面（会員・店舗・POC を選ぶ画面）へ進む。
  ///
  /// 会員側のログアウトと同じ遷移先にする。会員側と店舗側の操作を続けて行うときに、
  /// ログアウトのあと、そのまま、どちらのログインにも入れるようにするため。
  Future<void> _confirmAndLogOut() async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'ログアウトしますか？',
      message: '再度ログインするまで、注文を確認できなくなります。',
      confirmLabel: 'ログアウト',
    );
    if (confirmed != true || !mounted) {
      return;
    }

    // 非同期処理の前に取得しておく（サインアウトの完了後は、この画面の ref を使わない）
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final container = ProviderScope.containerOf(context, listen: false);
    final authService = ref.read(authServiceProvider);

    // 画面全体をローディングにしてから、サインアウトする
    setState(() => _isLoggingOut = true);
    try {
      await authService.signOutWithEmailAndPassword();
      // ランチャー画面が、ログアウト前のログイン状態を使い回さないようにする
      container.invalidate(initialAuthStateProvider);
      router.go(LauncherPage.routeName);
    } catch (error) {
      LoggerService.warn('店舗側のサインアウトに失敗しました', error);
      if (mounted) {
        setState(() => _isLoggingOut = false);
      }
      messenger.showSnackBar(
        const SnackBar(content: Text('サインアウトに失敗しました。'), duration: Duration(seconds: 3)),
      );
    }
  }
}

// ログアウト中の画面。中央にローディングだけを出し、戻る操作は受け付けない
class _LoggingOutScreen extends StatelessWidget {
  const _LoggingOutScreen();

  @override
  Widget build(BuildContext context) {
    return const PopScope(
      canPop: false,
      child: Scaffold(
        body: Center(
          child: CircularProgressIndicator(color: MyColors.circularProgressIndicatorColor),
        ),
      ),
    );
  }
}
