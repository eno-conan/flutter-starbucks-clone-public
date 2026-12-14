import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../../constants/design_tokens.g.dart';
import '../../../../constants/my_colors.dart';
import '../../../../provider/passkey_state_provider.dart';
import '../../../../services/passkey_auth_service.dart';
import '../../../../shared/widgets/dialogs/app_dialog.dart';
import '../../../../shared/widgets/headers/fixed_header.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';

/// パスキー設定画面
///
/// 登録済みパスキーの一覧表示・追加・削除を行う。
/// パスキーはアカウントに紐づくため、ここでの操作は全端末に反映される。
class PasskeySetting extends StatelessWidget {
  const PasskeySetting({super.key});
  static String routeName = 'setting_page_passkey_setting';

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) {
          return;
        }
        context.pop();
      },
      child: FixedHeaderCommonComponent(
        isLeadingIcon: true,
        onIconPressed: () {
          context.pop(context);
        },
        headerText: 'パスキー',
        body: const _Content(),
        isFab: false,
      ),
    );
  }
}

/// 一覧・追加・削除の本体
class _Content extends ConsumerStatefulWidget {
  const _Content();

  @override
  ConsumerState<_Content> createState() => _ContentState();
}

class _ContentState extends ConsumerState<_Content> {
  @override
  void initState() {
    super.initState();
    // ref を使う処理はビルド完了後に実行する（initState 中は InheritedWidget を参照できない）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initialize();
    });
  }

  Future<void> _initialize() async {
    await ref.read(passkeyStateProvider.notifier).checkAvailability();
    await _loadPasskeys();
  }

  Future<void> _loadPasskeys() async {
    try {
      await ref.read(passkeyStateProvider.notifier).loadPasskeys();
    } on PasskeyException catch (error) {
      if (!mounted) {
        return;
      }
      _showSnackBar(error.userMessage);
    }
  }

  /// この端末にパスキーを追加する
  Future<void> _registerPasskey() async {
    try {
      await ref.read(passkeyStateProvider.notifier).register();
      if (!mounted) {
        return;
      }
      _showSnackBar('パスキーを作成しました');
    } on PasskeyException catch (error) {
      if (!mounted) {
        return;
      }
      // ユーザーがキャンセルした場合は何も表示しない
      if (!error.isCancelled) {
        _showSnackBar(error.userMessage);
      }
      return;
    }

    await _loadPasskeys();
  }

  /// パスキーを削除する（確認ダイアログつき）
  Future<void> _deletePasskey(Passkey passkey) async {
    final confirmed = await showAppConfirmDialog(
      context,
      title: 'パスキーを削除しますか？',
      message: '削除すると、この端末ではパスキーでログインできなくなります。\nメールアドレスとパスワードでのログインは引き続き利用できます。',
      confirmLabel: '削除する',
    );

    if (!(confirmed ?? false)) {
      return;
    }

    try {
      await ref.read(passkeyStateProvider.notifier).delete(passkey.id);
      if (!mounted) {
        return;
      }
      _showSnackBar('パスキーを削除しました');
    } on PasskeyException catch (error) {
      if (!mounted) {
        return;
      }
      _showSnackBar(error.userMessage);
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 3)));
  }

  @override
  Widget build(BuildContext context) {
    final passkeyState = ref.watch(passkeyStateProvider);
    // 利用可否の判定が済むまで、また処理中はボタンを押せないようにする
    final canAddPasskey = passkeyState.canUsePasskey && !passkeyState.isLoading;

    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 20),
          children: [
            const _Description(),
            const SizedBox(height: 20),
            if (passkeyState.passkeys.isEmpty && !passkeyState.isLoading) const _EmptyMessage(),
            for (final passkey in passkeyState.passkeys)
              _PasskeyTile(passkey: passkey, onDeletePressed: () => _deletePasskey(passkey)),
            const SizedBox(height: 30),
            _AddPasskeyButton(onPressed: canAddPasskey ? _registerPasskey : null),
            if (passkeyState.isConfirmedUnavailable) ...[
              const SizedBox(height: 15),
              const _UnavailableMessage(),
            ],
          ],
        ),
        if (passkeyState.isLoading)
          const Positioned.fill(
            child: ColoredBox(
              color: Colors.black38,
              child: Center(
                child: CircularProgressIndicator(color: MyColors.circularProgressIndicatorColor),
              ),
            ),
          ),
      ],
    );
  }
}

/// 画面上部の説明文
class _Description extends StatelessWidget {
  const _Description();

  @override
  Widget build(BuildContext context) {
    return const MyCustomText(
      text: 'パスキーを登録すると、指紋・顔認証だけでログインできます。パスワードを端末に保存する必要はありません。',
      fontSize: 14,
      softwrap: true,
    );
  }
}

/// パスキーが1件も登録されていないときの表示
class _EmptyMessage extends StatelessWidget {
  const _EmptyMessage();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 20),
      child: MyCustomText(text: '登録済みのパスキーはありません', fontSize: 14, textColor: Colors.grey),
    );
  }
}

/// この端末でパスキーが使えないときの表示
class _UnavailableMessage extends StatelessWidget {
  const _UnavailableMessage();

  @override
  Widget build(BuildContext context) {
    return const MyCustomText(
      text: 'この端末ではパスキーを作成できません。画面ロック（PIN・指紋・顔認証）が設定されているか確認してください。',
      fontSize: 12,
      textColor: Colors.grey,
      softwrap: true,
    );
  }
}

/// 登録済みパスキー1件分の行
class _PasskeyTile extends StatelessWidget {
  const _PasskeyTile({required this.passkey, required this.onDeletePressed});

  final Passkey passkey;
  final VoidCallback onDeletePressed;

  @override
  Widget build(BuildContext context) {
    final createdAt = DateFormat('yyyy/MM/dd HH:mm').format(passkey.createdAt.toLocal());

    return Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: MyColors.settingDivider, width: 0.5)),
      ),
      child: ListTile(
        contentPadding: EdgeInsets.zero,
        title: MyCustomText(
          text: passkey.friendlyName ?? 'パスキー',
          fontSize: 16,
          fontWeight: FontWeight.bold,
        ),
        subtitle: MyCustomText(text: '作成日: $createdAt', fontSize: 12, textColor: Colors.grey),
        trailing: IconButton(
          icon: const Icon(Icons.delete_outline),
          color: Colors.redAccent,
          onPressed: onDeletePressed,
          tooltip: 'パスキーを削除',
        ),
      ),
    );
  }
}

/// パスキーを追加するボタン
class _AddPasskeyButton extends StatelessWidget {
  const _AddPasskeyButton({required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SizedBox(
        height: 50,
        // MyCustomText は既定で折り返さないため、ラベルが収まる幅を確保する
        width: 280,
        child: ElevatedButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.add, size: 24),
          // MyCustomText は既定で黒系の文字色を持ち、foregroundColor を上書きするため明示する
          label: const MyCustomText(
            text: 'この端末にパスキーを追加',
            fontSize: 15,
            fontWeight: FontWeight.w600,
            textColor: DesignTokens.colorSemanticActionOnPrimary,
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: MyColors.greenButton,
            foregroundColor: DesignTokens.colorSemanticActionOnPrimary,
            padding: const EdgeInsets.all(15),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
          ),
        ),
      ),
    );
  }
}
