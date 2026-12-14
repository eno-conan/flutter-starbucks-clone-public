import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../constants/my_colors.dart';
import '../../../../core/services/logger_service.dart';
import '../../../../services/auth_service.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';
import '../auth_error_message.dart';
import 'reset_password_link.dart';

/// メールアドレスとパスワードによるログインフォーム
class EmailPasswordLoginForm extends StatefulWidget {
  const EmailPasswordLoginForm({
    super.key,
    required this.authService,
    required this.onLoginSuccess,
    required this.onLoadingStateChanged,
    required this.showSnackBar,
  });
  final AuthService authService;
  final Future<void> Function() onLoginSuccess;
  final void Function(bool) onLoadingStateChanged;
  final void Function(String) showSnackBar;

  @override
  State<EmailPasswordLoginForm> createState() => _EmailPasswordLoginFormState();
}

class _EmailPasswordLoginFormState extends State<EmailPasswordLoginForm> {
  bool _isHiddenPassword = true; // パスワードの表示・非表示

  // メールアドレス・パスワード
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _isFormValid = false;

  @override
  void initState() {
    super.initState();
    // フォームの値が変更されるたびに検証
    _emailController.addListener(_validateForm);
    _passwordController.addListener(_validateForm);
  }

  @override
  void dispose() {
    _emailController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  // フォームのバリデーションを実行
  void _validateForm() {
    final newFormValid = _emailController.text.isNotEmpty && _passwordController.text.isNotEmpty;

    // 状態が変わった場合のみ setState を実行
    if (_isFormValid != newFormValid) {
      setState(() {
        _isFormValid = newFormValid;
      });
    }
  }

  /// パスワードの表示・非表示切り替え
  void _togglePasswordView() {
    setState(() {
      _isHiddenPassword = !_isHiddenPassword;
    });
  }

  /// Email、パスワードによる認証処理
  Future<void> _handleAuthenticationByEmailAndPassword() async {
    // キーボードを閉じる
    FocusScope.of(context).unfocus();

    widget.onLoadingStateChanged(true);

    final String? userData = await widget.authService.retrieveLoginUser();
    try {
      if (userData != null) {
        await widget.authService.signOutWithEmailAndPassword();
        widget.showSnackBar('サインアウトしました。');
      } else {
        await widget.authService.signInWithEmailAndPassword(
          _emailController.text,
          _passwordController.text,
        );
      }

      // 遷移前にローディングを解除
      if (mounted) {
        widget.onLoadingStateChanged(false);
      }

      // メイン画面への遷移
      // パスワードは呼び出し元へ渡さない（端末に保存する用途がなくなったため）
      await widget.onLoginSuccess();
    } on PlatformException catch (e) {
      if (mounted) {
        widget.onLoadingStateChanged(false);
      }

      if (kDebugMode) {
        LoggerService.warn('ログイン処理でエラー発生: $e');
      }
      widget.showSnackBar('認証処理に失敗しました(メールアドレス)');
    } catch (err) {
      if (mounted) {
        widget.onLoadingStateChanged(false);
      }
      widget.showSnackBar(authFailureMessage(err, method: 'メールアドレス'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _buildAuthByEmailAndPasswordForm(),
        const SizedBox(height: 20),
        _buildEmailAndPasswordLoginFabButton(),
        const SizedBox(height: 10),
        ResetPasswordLink(),
      ],
    );
  }

  Widget _buildEmailAndPasswordLoginFabButton() {
    return SizedBox(
      height: 50,
      width: 150,
      child: FilledButton(
        onPressed: _isFormValid
            ? () {
                if (_formKey.currentState!.validate()) {
                  _handleAuthenticationByEmailAndPassword();
                }
              }
            : null,
        style: FilledButton.styleFrom(
          backgroundColor: _isFormValid ? MyColors.greenButton : Colors.grey,
          padding: const EdgeInsets.symmetric(horizontal: 20),
        ),
        child: const MyCustomText(
          text: 'ログイン',
          textColor: Colors.white,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  /// Email, Passwordによるログインフォーム
  Widget _buildAuthByEmailAndPasswordForm() {
    return Form(
      key: _formKey,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 5),
        child: Column(
          spacing: 10,
          crossAxisAlignment: .start,
          children: [
            TextFormField(
              key: Key('login_form_email'),
              controller: _emailController,
              decoration: InputDecoration(labelText: 'メールアドレス', border: UnderlineInputBorder()),
              keyboardType: TextInputType.emailAddress,
              keyboardAppearance: Brightness.light,
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'メールアドレスを入力してください';
                }
                return null;
              },
            ),

            TextFormField(
              key: Key('login_form_password'),
              controller: _passwordController,
              decoration: InputDecoration(
                labelText: 'パスワード',
                border: UnderlineInputBorder(),
                suffixIcon: GestureDetector(
                  onTap: _togglePasswordView,
                  child: Icon(_isHiddenPassword ? Icons.visibility : Icons.visibility_off),
                ),
              ),
              obscureText: _isHiddenPassword,
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'パスワードを入力してください';
                }
                return null;
              },
            ),
          ],
        ),
      ),
    );
  }
}
