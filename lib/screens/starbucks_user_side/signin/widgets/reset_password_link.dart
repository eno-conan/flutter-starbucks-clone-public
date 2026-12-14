import 'package:flutter/material.dart';

import '../../../../constants/design_tokens.g.dart';
import '../../../../constants/id_keys.dart';
import '../../../../shared/helpers/launch_url.dart';

/// パスワードリセットへ遷移するリンク
class ResetPasswordLink extends StatelessWidget {
  const ResetPasswordLink({super.key});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        launchURL(Uri.parse(AppConstants.starbucksWebUrl));
      },
      child: Text(
        'パスワードをお忘れの方',
        style: TextStyle(
          decoration: TextDecoration.underline,
          color: DesignTokens.colorSemanticTextMuted,
        ),
      ),
    );
  }
}
