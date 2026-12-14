import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../constants/design_tokens.g.dart';
import '../../../../core/services/logger_service.dart';
import '../../../../services/auth_service.dart';
import '../auth_error_message.dart';

/// Googleアカウントによるログインボタン
class GoogleLoginButton extends StatelessWidget {
  const GoogleLoginButton({
    super.key,
    required this.authService,
    required this.isLoading,
    required this.email,
    required this.onLoginSuccess,
    required this.onLoadingStateChanged,
    required this.showSnackBar,
  });
  final AuthService authService;
  final bool isLoading;
  final String? email;
  final Future<void> Function() onLoginSuccess;
  final void Function(bool) onLoadingStateChanged;
  final void Function(String) showSnackBar;

  /// Googleアカウントによる認証処理
  Future<void> _handleAuthenticationByGoogle(BuildContext context) async {
    onLoadingStateChanged(true);
    try {
      if (email != null) {
        await authService.signOutWithEmailAndPassword();
        showSnackBar('サインアウトしました。');
      } else {
        // ブラウザを開いて Google OAuth 認証（コールバックは app.dart で処理）
        await authService.signInWithGoogleOAuth();
        // ブラウザが開いたのでローディングを解除（認証完了はディープリンクで処理）
        if (context.mounted) {
          onLoadingStateChanged(false);
        }
        return;
      }
    } on PlatformException catch (e) {
      if (context.mounted) {
        onLoadingStateChanged(false);
      }

      if (kDebugMode) {
        LoggerService.warn(email != null ? 'ログアウト処理でエラー発生: $e' : 'ログイン処理でエラー発生: $e');
      }
      showSnackBar('認証処理に失敗しました(PlatformException)');
    } catch (err) {
      if (context.mounted) {
        onLoadingStateChanged(false);
      }
      showSnackBar(authFailureMessage(err, method: 'Google'));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ElevatedButton(
      style: ElevatedButton.styleFrom(
        elevation: 1,
        backgroundColor: Colors.white,
        // 共通テーマの ElevatedButton は文字色が白（緑ボタン用）。白地では見えないため、文字色を指定する
        foregroundColor: DesignTokens.colorSemanticTextPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
      ),
      onPressed: isLoading ? null : () => _handleAuthenticationByGoogle(context),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Image.asset('assets/google_logo.png', height: 24),
          const SizedBox(width: 15),
          Text(email != null ? '' : 'Googleログイン', style: const TextStyle(fontSize: 16)),
        ],
      ),
    );
  }
}
