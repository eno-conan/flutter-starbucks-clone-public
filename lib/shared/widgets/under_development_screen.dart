import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../constants/my_colors.dart';
import 'headers/fixed_header.dart';
import 'texts/my_custom_text.dart';

/// 未実装の機能であることを伝える画面
///
/// 実装予定だが未着手の UI から遷移させる。
/// タップしても何も起きない状態だと不具合と区別がつかないため、
/// 開発中であることを明示したうえで直前の画面へ戻れるようにする。
///
/// 遷移する側はクエリパラメータで機能名を渡す。
/// ```dart
/// context.push('${UnderDevelopment.routeName}?feature=会員情報変更');
/// ```
class UnderDevelopment extends StatelessWidget {
  const UnderDevelopment({super.key, this.featureName});
  static String routeName = '/under_development';

  /// 遷移元の機能名。ヘッダーに表示する
  final String? featureName;

  @override
  Widget build(BuildContext context) {
    return FixedHeaderCommonComponent(
      isLeadingIcon: true,
      onIconPressed: () => context.pop(),
      headerText: featureName?.isNotEmpty ?? false ? featureName! : '開発中',
      body: const _Content(),
      isFab: false,
    );
  }
}

/// 画面中央に表示する開発中の案内
class _Content extends StatelessWidget {
  const _Content();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.construction, size: 72, color: MyColors.greyText),
          const SizedBox(height: 24),
          const MyCustomText(text: '開発中です！', fontSize: 20, fontWeight: FontWeight.bold),
          const SizedBox(height: 12),
          const MyCustomText(
            text: 'この機能は現在準備中です。\nもうしばらくお待ちください。',
            fontSize: 14,
            textColor: MyColors.greyText,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 32),
          OutlinedButton(
            onPressed: () => context.pop(),
            style: OutlinedButton.styleFrom(
              foregroundColor: MyColors.greenButton,
              side: const BorderSide(color: MyColors.greenButton, width: 0.8),
              padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 12),
              shape: const StadiumBorder(),
            ),
            child: const MyCustomText(
              text: '戻る',
              fontSize: 16,
              textColor: MyColors.greenButton,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}
