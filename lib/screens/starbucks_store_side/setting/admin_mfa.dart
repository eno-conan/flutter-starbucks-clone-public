import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../constants/design_tokens.g.dart';
import '../../../core/models/admin_mfa.dart';
import '../../../provider/admin_mfa_provider.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import '../../starbucks_user_side/home/main.dart';
import '../mobileorder/orders.dart';
import 'main.dart';

/// 管理者の MFA（TOTP）画面。認証アプリの登録と、6 桁コードの検証を 1 画面で行う。
///
/// - 未登録: 認証アプリへ渡す方法を 3 つ出す。スマホ 1 台で登録する人は、自分の画面の QR を
///   読み取れないので、「認証アプリで開く」かシークレットのコピーを使う。QR は別の端末で読む用。
/// - 登録済み: 認証アプリの 6 桁コードを入れる。
/// - 済んだら、戻れるなら戻り、戻れなければ [redirectTo]（無ければ店舗側の設定）へ進む。
///
/// 画面で促すだけでは防御にならない。本当の防御は Edge Function `createStoreAccount` の aal2 確認。
class AdminMfaScreen extends ConsumerStatefulWidget {
  const AdminMfaScreen({super.key, this.redirectTo, this.launcher = launchExternally});

  static String routeName = '/starbucks_store_side_setting/admin_mfa';

  /// クエリパラメータ名。MFA を済ませたあとの遷移先（アプリ内のパス）を渡す。
  static const String redirectQueryKey = 'redirect';

  /// MFA を済ませたあとの遷移先。戻れる（push で来た）ときは使わない。
  final String? redirectTo;

  /// URI を別のアプリで開く関数。開けたら true。テストで差し替える。
  final Future<bool> Function(Uri uri) launcher;

  /// 既定の [launcher]。`launchUrl` は開けないとき false を返すだけなので、その戻り値で判定する
  /// （`canLaunchUrl` は Android 11 以降の `queries` が無いと false になるため使わない）。
  static Future<bool> launchExternally(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  /// 済んだあとに進んでよい遷移先。ここに無いパスは受け付けない。
  ///
  /// 理由: クエリパラメータは外から書き換えられるため、任意のパスへ遷移させない。
  static final Set<String> _allowedRedirects = {
    StoreSideOrderList.routeName,
    StoreSideSetting.routeName,
    Home.routeName,
  };

  /// クエリパラメータの値を、許可された遷移先に絞る。許可されていなければ null。
  static String? resolveRedirect(String? requested) {
    return requested != null && _allowedRedirects.contains(requested) ? requested : null;
  }

  @override
  ConsumerState<AdminMfaScreen> createState() => _AdminMfaScreenState();
}

class _AdminMfaScreenState extends ConsumerState<AdminMfaScreen> {
  static const int _codeLength = 6;
  static const double _buttonMinHeight = 48;

  final _codeController = TextEditingController();
  bool _finished = false;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  void _finish() {
    if (_finished || !mounted) {
      return;
    }
    _finished = true;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go(widget.redirectTo ?? StoreSideSetting.routeName);
    }
  }

  Future<void> _copySecret(String secret) async {
    await Clipboard.setData(ClipboardData(text: secret));
    if (!mounted) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('シークレットをコピーしました')));
  }

  Future<void> _openAuthenticatorApp(String uri) async {
    var launched = false;
    try {
      launched = await widget.launcher(Uri.parse(uri));
    } catch (_) {
      // 起動できない端末では false と同じ扱いにして、コピーの案内を出す
    }
    if (!mounted || launched) {
      return;
    }
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('開ける認証アプリが見つかりません。シークレットをコピーして、認証アプリに入力してください')));
  }

  void _verify(String factorId) {
    ref.read(adminMfaProvider.notifier).verify(factorId: factorId, code: _codeController.text);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(adminMfaStatusProvider, (previous, next) {
      if (next.value?.requirement == AdminMfaRequirement.satisfied) {
        _finish();
      }
    });
    final status = ref.watch(adminMfaStatusProvider);
    final state = ref.watch(adminMfaProvider);

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new),
          tooltip: '戻る',
          onPressed: () =>
              context.canPop() ? context.pop() : context.go(StoreSideSetting.routeName),
        ),
        title: const MyCustomText(text: '認証アプリでの確認', fontSize: 20),
      ),
      body: SafeArea(
        child: status.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (error, stackTrace) => _Message(
            text: '状態を取得できませんでした。時間をおいて、もう一度お試しください',
            actionLabel: '再読み込み',
            onAction: () => ref.invalidate(adminMfaStatusProvider),
          ),
          data: (data) => SingleChildScrollView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                switch (data.requirement) {
                  AdminMfaRequirement.satisfied => const MyCustomText(
                    text: '確認が済んでいます',
                    softwrap: true,
                  ),
                  AdminMfaRequirement.needsEnroll => _EnrollSection(
                    enrollment: state.enrollment,
                    isSubmitting: state.isSubmitting,
                    onStart: () => ref.read(adminMfaProvider.notifier).startEnroll(),
                    onCopy: _copySecret,
                    onOpenApp: _openAuthenticatorApp,
                  ),
                  AdminMfaRequirement.needsVerify => const MyCustomText(
                    text: '認証アプリに表示されている 6 桁のコードを入力してください',
                    softwrap: true,
                  ),
                },
                if (_factorIdFor(data, state) case final factorId?) ...[
                  const SizedBox(height: 16),
                  _CodeField(controller: _codeController, length: _codeLength),
                  const SizedBox(height: 16),
                  if (state.errorMessage != null) ...[
                    MyCustomText(
                      text: state.errorMessage!,
                      textColor: Theme.of(context).colorScheme.error,
                      softwrap: true,
                    ),
                    const SizedBox(height: 16),
                  ],
                  _VerifyButton(
                    controller: _codeController,
                    length: _codeLength,
                    isSubmitting: state.isSubmitting,
                    minHeight: _buttonMinHeight,
                    onPressed: () => _verify(factorId),
                  ),
                ] else if (state.errorMessage != null) ...[
                  const SizedBox(height: 16),
                  MyCustomText(
                    text: state.errorMessage!,
                    textColor: Theme.of(context).colorScheme.error,
                    softwrap: true,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// コードを入れる対象の因子 ID。入れる段階でなければ null。
  ///
  /// 登録済みなら既存の因子、未登録なら登録を始めたあとの因子。
  String? _factorIdFor(AdminMfaStatus status, AdminMfaState state) {
    switch (status.requirement) {
      case AdminMfaRequirement.needsVerify:
        return status.factorId;
      case AdminMfaRequirement.needsEnroll:
        return state.enrollment?.factorId;
      case AdminMfaRequirement.satisfied:
        return null;
    }
  }
}

/// 登録の案内。登録を始める前はボタンだけ、始めたあとは渡し方を 3 つ出す。
class _EnrollSection extends StatelessWidget {
  const _EnrollSection({
    required this.enrollment,
    required this.isSubmitting,
    required this.onStart,
    required this.onCopy,
    required this.onOpenApp,
  });

  final TotpEnrollment? enrollment;
  final bool isSubmitting;
  final VoidCallback onStart;
  final ValueChanged<String> onCopy;
  final ValueChanged<String> onOpenApp;

  @override
  Widget build(BuildContext context) {
    final enrollment = this.enrollment;
    if (enrollment == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const MyCustomText(
            text: '店舗アカウントを作るには、認証アプリ（Google Authenticator など）での確認が必要です。\n先に認証アプリを入れてから、登録を始めてください',
            softwrap: true,
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: isSubmitting ? null : onStart,
              style: FilledButton.styleFrom(
                backgroundColor: DesignTokens.colorSemanticActionPrimary,
                minimumSize: const Size(0, _AdminMfaScreenState._buttonMinHeight),
              ),
              child: const MyCustomText(
                text: '登録を始める',
                fontWeight: FontWeight.w500,
                textColor: DesignTokens.colorSemanticActionOnPrimary,
              ),
            ),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const MyCustomText(text: '1. 認証アプリに登録する', fontWeight: FontWeight.bold),
        const SizedBox(height: 8),
        const MyCustomText(text: 'このスマホで登録するときは、次のどちらかを使います。', softwrap: true),
        const SizedBox(height: 8),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: () => onOpenApp(enrollment.uri),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, _AdminMfaScreenState._buttonMinHeight),
            ),
            child: const MyCustomText(
              text: '認証アプリで開く',
              textColor: DesignTokens.colorSemanticActionPrimary,
            ),
          ),
        ),
        const SizedBox(height: 8),
        const MyCustomText(text: 'または、シークレットをコピーして、認証アプリの「セットアップキーを入力」に貼り付けます。', softwrap: true),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(child: SelectableText(enrollment.secret)),
            IconButton(
              icon: const Icon(Icons.copy),
              tooltip: 'シークレットをコピー',
              onPressed: () => onCopy(enrollment.secret),
            ),
          ],
        ),
        const SizedBox(height: 16),
        const MyCustomText(text: 'パソコンやタブレットで登録するときは、別のスマホの認証アプリでこの QR を読み取ります。', softwrap: true),
        const SizedBox(height: 8),
        Center(
          child: QrImageView(
            key: const ValueKey('admin_mfa_qr'),
            data: enrollment.uri,
            size: 180,
            backgroundColor: Colors.white,
          ),
        ),
        const SizedBox(height: 16),
        const MyCustomText(text: '2. 表示された 6 桁のコードを入力する', fontWeight: FontWeight.bold),
      ],
    );
  }
}

/// 6 桁のコードを入れる欄。
class _CodeField extends StatelessWidget {
  const _CodeField({required this.controller, required this.length});

  final TextEditingController controller;
  final int length;

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      autocorrect: false,
      enableSuggestions: false,
      autofillHints: const [AutofillHints.oneTimeCode],
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(length),
      ],
      decoration: InputDecoration(labelText: '$length桁のコード'),
    );
  }
}

/// 「確認する」ボタン。6 桁そろうまで押せない。
class _VerifyButton extends StatelessWidget {
  const _VerifyButton({
    required this.controller,
    required this.length,
    required this.isSubmitting,
    required this.minHeight,
    required this.onPressed,
  });

  final TextEditingController controller;
  final int length;
  final bool isSubmitting;
  final double minHeight;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: controller,
      builder: (context, value, _) {
        final ready = value.text.length == length && !isSubmitting;
        return SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: ready ? onPressed : null,
            style: FilledButton.styleFrom(
              backgroundColor: DesignTokens.colorSemanticActionPrimary,
              minimumSize: Size(0, minHeight),
            ),
            child: isSubmitting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: DesignTokens.colorSemanticActionOnPrimary,
                    ),
                  )
                : const MyCustomText(
                    text: '確認する',
                    fontWeight: FontWeight.w500,
                    textColor: DesignTokens.colorSemanticActionOnPrimary,
                  ),
          ),
        );
      },
    );
  }
}

/// 中央のメッセージと、任意の操作ボタン。
class _Message extends StatelessWidget {
  const _Message({required this.text, this.actionLabel, this.onAction});

  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MyCustomText(text: text, softwrap: true),
          if (actionLabel != null) ...[
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: onAction,
              child: MyCustomText(text: actionLabel!),
            ),
          ],
        ],
      ),
    );
  }
}
