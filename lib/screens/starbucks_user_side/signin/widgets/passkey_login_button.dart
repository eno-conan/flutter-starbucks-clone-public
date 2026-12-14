import 'package:flutter/material.dart';

import '../../../../constants/design_tokens.g.dart';
import '../../../../constants/my_colors.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';

/// パスキーでログインするボタン
class PasskeyLoginButton extends StatelessWidget {
  const PasskeyLoginButton({super.key, required this.onPressed});

  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 50,
      width: 240,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.fingerprint, size: 24),
        // MyCustomText は既定で黒系の文字色を持ち、foregroundColor を上書きするため明示する
        label: const MyCustomText(
          text: 'パスキーでログイン',
          fontSize: 16,
          fontWeight: FontWeight.w600,
          textColor: DesignTokens.colorSemanticTextPrimary,
        ),
        style: ElevatedButton.styleFrom(
          backgroundColor: MyColors.backgroundGold,
          foregroundColor: DesignTokens.colorSemanticTextPrimary,
          padding: const EdgeInsets.all(15),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(25), // より丸みを持たせる
          ),
        ),
      ),
    );
  }
}
