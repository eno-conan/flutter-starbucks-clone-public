import 'package:flutter/material.dart';

import '../../../../constants/design_tokens.g.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';

/// ホーム画面の案内カード（左に見出しとボタン、右にアイコン）
///
/// 色は呼び出し側が [DesignTokens] から選んで渡す。カード全体とボタンのどちらを
/// タップしても [onPressed] が呼ばれる。見出しは折り返すので、高さは固定しない。
class PromoBannerCard extends StatelessWidget {
  const PromoBannerCard({
    super.key,
    this.eyebrow,
    required this.title,
    this.subtitle,
    required this.buttonLabel,
    required this.onPressed,
    required this.icon,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.iconColor,
  });

  /// 見出しの上の小さな英字ラベル（例: `WHAT'S NEW`）
  final String? eyebrow;
  final String title;

  /// 見出しの下の補足（例: 住所）
  final String? subtitle;
  final String buttonLabel;
  final VoidCallback onPressed;
  final IconData icon;
  final Color backgroundColor;
  final Color foregroundColor;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Material(
        color: backgroundColor,
        child: InkWell(
          onTap: onPressed,
          splashColor: DesignTokens.colorSemanticStateSplash,
          // ボタンと同じ操作なので、スクリーンリーダーには二重に読ませない
          excludeFromSemantics: true,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 200),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: Row(
                children: [
                  Expanded(
                    flex: 6,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (eyebrow != null) ...[
                          MyCustomText(
                            text: eyebrow!,
                            fontSize: 12,
                            textColor: foregroundColor,
                            useEnglishFont: true,
                          ),
                          const SizedBox(height: 8),
                        ],
                        MyCustomText(
                          text: title,
                          fontSize: 18,
                          fontWeight: FontWeight.w500,
                          textColor: foregroundColor,
                          softwrap: true,
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: 4),
                          MyCustomText(
                            text: subtitle!,
                            fontSize: 13,
                            textColor: foregroundColor,
                            softwrap: true,
                          ),
                        ],
                        const SizedBox(height: 20),
                        ElevatedButton(
                          onPressed: onPressed,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: DesignTokens.colorSemanticBackgroundSurface,
                            foregroundColor: DesignTokens.colorSemanticTextPrimary,
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
                          ),
                          child: MyCustomText(
                            text: buttonLabel,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            textColor: DesignTokens.colorSemanticTextPrimary,
                            softwrap: true,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 4,
                    child: ExcludeSemantics(child: Icon(icon, size: 88, color: iconColor)),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
