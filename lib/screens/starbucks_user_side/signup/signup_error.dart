import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../constants/my_colors.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import '../signin/login.dart';
import '../signup_pre/pre_signup.dart';

///会員情報失敗画面（入力画面を表示しないケース）
///
/// トークンが無効・期限切れ・使用済み・不明のどれでも、サーバーは区別せずに 0 行を返す
/// （トークンの存在を第三者に推測させないため）。そのため理由は特定せず、次の行動を案内する。
class SignUpError extends ConsumerWidget {
  const SignUpError({super.key});
  static String routeName = '/starbucks_signup_failed_page';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(body: Column(children: const [_Header(), _Contents()]));
  }
}

/// ヘッダー
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    // 少し浮かせる
    return Material(
      elevation: 1.0,
      child: Container(
        width: double.infinity,
        color: Colors.white,
        padding: const EdgeInsets.only(left: 15, right: 15, bottom: 10),
        child: const MyCustomText(text: '会員登録', fontSize: 28),
      ),
    );
  }
}

class _Buttons extends StatelessWidget {
  const _Buttons();

  @override
  Widget build(BuildContext context) {
    return Column(
      spacing: 12,
      crossAxisAlignment: .stretch,
      children: [
        FilledButton(
          onPressed: () => context.go(PreSignUp.routeName),
          style: FilledButton.styleFrom(
            backgroundColor: MyColors.greenButton,
            minimumSize: const Size(0, 50),
          ),
          child: const MyCustomText(text: '会員登録をやり直す', fontSize: 16, textColor: Colors.white),
        ),
        OutlinedButton(
          onPressed: () => context.go(LoginPage.routeName),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 50)),
          child: const MyCustomText(text: 'ログインする', fontSize: 16),
        ),
      ],
    );
  }
}

class _Contents extends StatelessWidget {
  const _Contents();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      child: Column(
        spacing: 20,
        crossAxisAlignment: .start,
        children: const [
          MyCustomText(text: 'エラーが発生しました', fontSize: 20, fontWeight: FontWeight.bold),
          MyCustomText(
            text: 'この登録用URLは、有効期限（30分）が切れているか、すでに使用されています。',
            fontSize: 14,
            textColor: MyColors.greyText,
            softwrap: true,
          ),
          MyCustomText(
            text: 'すでに会員登録がお済みの場合は、ログインしてください。まだの場合は、もう一度はじめから会員登録をしてください。',
            fontSize: 14,
            textColor: MyColors.greyText,
            softwrap: true,
          ),
          _Buttons(),
        ],
      ),
    );
  }
}
