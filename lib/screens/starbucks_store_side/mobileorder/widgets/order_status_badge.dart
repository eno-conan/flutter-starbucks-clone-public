import 'package:flutter/material.dart';

import '../../../../constants/design_tokens.g.dart';
import '../../../../constants/provided_status.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';

/// 店舗側の注文の状態を示すバッジ。色だけでなく文字（表示名）でも状態を示す。
class OrderStatusBadge extends StatelessWidget {
  const OrderStatusBadge({super.key, required this.status});

  final ProvidedStatus status;

  @override
  Widget build(BuildContext context) {
    // 準備完了は緑の塗り（白文字）、それ以外は薄いグレーの背景に枠線と濃い文字
    final isPreparing = status == ProvidedStatus.preparing;
    final backgroundColor = isPreparing
        ? DesignTokens.colorSemanticActionPrimary
        : DesignTokens.colorSemanticBackgroundSubtle;
    final textColor = isPreparing
        ? DesignTokens.colorSemanticActionOnPrimary
        : DesignTokens.colorSemanticTextPrimary;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: backgroundColor,
        border: Border.all(
          color: isPreparing
              ? DesignTokens.colorSemanticActionPrimary
              : DesignTokens.colorSemanticBorderDefault,
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: MyCustomText(
          text: status.displayName,
          fontSize: 14,
          fontWeight: FontWeight.w500,
          textColor: textColor,
        ),
      ),
    );
  }
}
