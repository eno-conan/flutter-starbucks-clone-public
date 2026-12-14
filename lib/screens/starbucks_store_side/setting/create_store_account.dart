import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../constants/design_tokens.g.dart';
import '../../../core/models/admin_mfa.dart';
import '../../../provider/admin_mfa_provider.dart';
import '../../../provider/store_admin_provider.dart';
import '../../../shared/widgets/dialogs/app_dialog.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import '../../starbucks_user_side/signup/signup.dart';
import 'admin_mfa.dart';

/// 店舗アカウントの追加画面（管理者専用）。
///
/// メール・店舗番号・初期パスワードを入れて、Edge Function `createStoreAccount` を呼ぶ。
/// 初期パスワードは管理者が決めて、店舗に伝える。
/// 管理者でないときは「権限がありません」を出す（URL を直接開かれたとき用。
/// 本当の防御は関数側）。
class CreateStoreAccountScreen extends ConsumerStatefulWidget {
  const CreateStoreAccountScreen({super.key});

  @override
  ConsumerState<CreateStoreAccountScreen> createState() => _CreateStoreAccountScreenState();
}

class _CreateStoreAccountScreenState extends ConsumerState<CreateStoreAccountScreen> {
  static const int _storeNumberLength = 4;
  static final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');
  static const double _buttonMinHeight = 48;

  final _formKey = GlobalKey<FormState>();
  final _emailController = TextEditingController();
  final _storeNumberController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;

  // 入力欄を作り直すための世代。増やすと TextFormField が新しい State で作り直される
  int _fieldsGeneration = 0;

  @override
  void dispose() {
    _emailController.dispose();
    _storeNumberController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  String? _validateEmail(String? value) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) {
      return 'メールアドレスを入力してください';
    }
    return _emailPattern.hasMatch(text) ? null : 'メールアドレスの形式が正しくありません';
  }

  String? _validateStoreNumber(String? value) {
    final text = value ?? '';
    return RegExp(r'^\d{4}$').hasMatch(text) ? null : '店舗番号は4桁の数字で入力してください';
  }

  String? _validatePassword(String? value) {
    final text = value ?? '';
    if (text.isEmpty) {
      return '初期パスワードを入力してください';
    }
    return text.isValidPassword ? null : '初期パスワードの条件を満たしていません';
  }

  void _submit({bool confirmDuplicate = false}) {
    if (!confirmDuplicate && !(_formKey.currentState?.validate() ?? false)) {
      return;
    }
    ref
        .read(createStoreAccountProvider.notifier)
        .submit(
          email: _emailController.text.trim(),
          storeNumber: _storeNumberController.text,
          password: _passwordController.text,
          confirmDuplicate: confirmDuplicate,
        );
  }

  /// 成功後に入力を空にする。何も触っていない状態に戻す。
  ///
  /// `Form.reset()` だけだと、通信待ちの間に画面が再描画されたとき、欄の内部の値が
  /// 「入力済みの文字」に戻ってしまう（`TextFormField` の `initialValue` は
  /// 再描画のたびにコントローラーの文字になる）。画面は空なのに内部の値だけ残るため、
  /// 後でカーソル位置などの通知が来ると空欄エラーが出る。
  /// そこで、コントローラーを空にして `Form` の記録を戻したあと、欄ごと作り直す。
  void _clearForm() {
    _emailController.clear();
    _storeNumberController.clear();
    _passwordController.clear();
    _formKey.currentState?.reset();
    setState(() => _fieldsGeneration++);
  }

  Future<void> _onStateChanged(
    CreateStoreAccountState? previous,
    CreateStoreAccountState next,
  ) async {
    final notifier = ref.read(createStoreAccountProvider.notifier);
    if (next.needsDuplicateConfirm) {
      final confirmed = await showAppConfirmDialog(
        context,
        title: '店舗アカウントを追加しますか？',
        message: 'この店舗番号には、すでに店舗アカウントがあります。追加で作りますか？',
        confirmLabel: '作る',
        cancelLabel: 'やめる',
        barrierDismissible: false,
      );
      if (!mounted) {
        return;
      }
      if (confirmed ?? false) {
        _submit(confirmDuplicate: true);
      } else {
        notifier.cancelDuplicateConfirm();
      }
    } else if (next.succeeded) {
      _clearForm();
      await showAppAlertDialog(context, title: '作成しました', message: '初期パスワードを店舗に伝えてください。');
      if (!mounted) {
        return;
      }
      notifier.acknowledgeSuccess();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isAdmin = ref.watch(isStoreAdminProvider);
    ref.listen(createStoreAccountProvider, _onStateChanged);
    final state = ref.watch(createStoreAccountProvider);
    // 管理者のときだけ、認証アプリでの確認（aal2）が済んでいるかを調べる。
    // 画面で促すだけで、本当の防御は Edge Function 側の aal2 確認
    final mfaStatus = isAdmin ? ref.watch(adminMfaStatusProvider) : null;
    final isMfaSatisfied = mfaStatus?.value?.requirement == AdminMfaRequirement.satisfied;

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0,
        backgroundColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new),
          tooltip: '戻る',
          onPressed: () => context.pop(),
        ),
        title: const MyCustomText(text: '店舗アカウントを追加', fontSize: 20),
      ),
      body: SafeArea(
        child: isAdmin && isMfaSatisfied
            ? SingleChildScrollView(
                keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                child: Form(
                  key: _formKey,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextFormField(
                        key: ValueKey('email-$_fieldsGeneration'),
                        controller: _emailController,
                        keyboardType: TextInputType.emailAddress,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.next,
                        decoration: const InputDecoration(labelText: 'メールアドレス'),
                        validator: _validateEmail,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: ValueKey('store-number-$_fieldsGeneration'),
                        controller: _storeNumberController,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.next,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(_storeNumberLength),
                        ],
                        decoration: const InputDecoration(labelText: '店舗番号（4桁）'),
                        validator: _validateStoreNumber,
                      ),
                      const SizedBox(height: 16),
                      TextFormField(
                        key: ValueKey('password-$_fieldsGeneration'),
                        controller: _passwordController,
                        obscureText: _obscurePassword,
                        autocorrect: false,
                        enableSuggestions: false,
                        textInputAction: TextInputAction.done,
                        decoration: InputDecoration(
                          labelText: '初期パスワード',
                          helperText: '6〜20文字。英大文字・英小文字と、数字または記号をそれぞれ含めてください',
                          helperMaxLines: 3,
                          errorMaxLines: 2,
                          suffixIcon: IconButton(
                            icon: Icon(_obscurePassword ? Icons.visibility_off : Icons.visibility),
                            tooltip: _obscurePassword ? 'パスワードを表示' : 'パスワードを隠す',
                            onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                          ),
                        ),
                        validator: _validatePassword,
                      ),
                      const SizedBox(height: 16),
                      if (state.errorMessage != null) ...[
                        MyCustomText(
                          text: state.errorMessage!,
                          textColor: Theme.of(context).colorScheme.error,
                          softwrap: true,
                        ),
                        const SizedBox(height: 16),
                      ],
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: state.isSubmitting ? null : _submit,
                          style: FilledButton.styleFrom(
                            backgroundColor: DesignTokens.colorSemanticActionPrimary,
                            minimumSize: const Size(0, _buttonMinHeight),
                          ),
                          child: state.isSubmitting
                              ? const SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: DesignTokens.colorSemanticActionOnPrimary,
                                  ),
                                )
                              : const MyCustomText(
                                  text: '追加する',
                                  fontWeight: FontWeight.w500,
                                  textColor: DesignTokens.colorSemanticActionOnPrimary,
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : _AccessNotice(
                isAdmin: isAdmin,
                mfaStatus: mfaStatus,
                onRetry: () => ref.invalidate(adminMfaStatusProvider),
                onVerify: () => context.push(AdminMfaScreen.routeName),
              ),
      ),
    );
  }
}

/// フォームを出せないときの案内。管理者でなければ「権限がありません」、
/// 管理者で認証アプリでの確認が済んでいなければ、その確認へ進むボタンを出す。
class _AccessNotice extends StatelessWidget {
  const _AccessNotice({
    required this.isAdmin,
    required this.mfaStatus,
    required this.onRetry,
    required this.onVerify,
  });

  final bool isAdmin;

  /// 管理者のときだけ non-null。
  final AsyncValue<AdminMfaStatus>? mfaStatus;
  final VoidCallback onRetry;
  final VoidCallback onVerify;

  @override
  Widget build(BuildContext context) {
    final status = mfaStatus;
    if (!isAdmin || status == null) {
      return const Padding(
        padding: EdgeInsets.all(15),
        child: MyCustomText(text: '権限がありません', fontSize: 16, softwrap: true),
      );
    }
    if (status.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final failed = status.hasError;
    return Padding(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MyCustomText(
            text: failed ? '認証の状態を取得できませんでした。時間をおいて、もう一度お試しください' : '店舗アカウントを作るには、認証アプリでの確認が必要です',
            fontSize: 16,
            softwrap: true,
          ),
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: failed ? onRetry : onVerify,
              style: FilledButton.styleFrom(
                backgroundColor: DesignTokens.colorSemanticActionPrimary,
                minimumSize: const Size(0, 48),
              ),
              child: MyCustomText(
                text: failed ? '再読み込み' : '認証アプリで確認する',
                fontWeight: FontWeight.w500,
                textColor: DesignTokens.colorSemanticActionOnPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
