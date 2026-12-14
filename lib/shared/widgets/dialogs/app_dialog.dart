import 'package:flutter/material.dart';

import '../../../constants/design_tokens.g.dart';
import '../texts/my_custom_text.dart';

/// 確認ダイアログ（キャンセル / OK の2ボタン）を表示する共通部品。
///
/// 背景・角丸は `app.dart` の `dialogTheme` に任せるため、ここでは色や角丸を指定しない。
/// 戻り値は OK なら `true`、キャンセルなら `false`、ダイアログ外タップで閉じたら `null`。
/// 素の `AlertDialog` を画面側で直接書かず、この関数を使う（#1003）。
Future<bool?> showAppConfirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  Widget? content,
  String confirmLabel = 'OK',
  String cancelLabel = 'キャンセル',
  bool barrierDismissible = true,
}) {
  return showDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: Colors.black54,
    builder: (BuildContext context) {
      return _AppDialog(
        title: title,
        message: message,
        content: content,
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(false),
            style: OutlinedButton.styleFrom(
              foregroundColor: DesignTokens.colorSemanticActionPrimary,
              side: const BorderSide(color: DesignTokens.colorSemanticActionPrimary, width: 0.8),
              padding: const EdgeInsets.symmetric(horizontal: 25),
              minimumSize: const Size(0, 32),
            ),
            child: MyCustomText(
              text: cancelLabel,
              textColor: DesignTokens.colorSemanticActionPrimary,
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: DesignTokens.colorSemanticActionPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 25),
              minimumSize: const Size(0, 32),
            ),
            child: MyCustomText(
              text: confirmLabel,
              textColor: DesignTokens.colorSemanticActionOnPrimary,
            ),
          ),
        ],
      );
    },
  );
}

/// 選択肢が2つある確認ダイアログ（キャンセル / 副の選択肢 / 主の選択肢の3ボタン）を表示する共通部品。
///
/// 「追加する / 置き換える」のように、どちらかを選ぶ必要がある確認に使う。
/// 主の選択肢は塗りつぶし、副の選択肢は枠線、キャンセルは文字だけで描き、
/// 3つを右寄せで横に並べる（幅が足りないときだけ折り返す）。
/// 戻り値は選んだ選択肢の値。キャンセル・ダイアログ外タップで閉じたら `null`。
Future<T?> showAppChoiceDialog<T>(
  BuildContext context, {
  required String title,
  required String primaryLabel,
  required T primaryValue,
  required String secondaryLabel,
  required T secondaryValue,
  String? message,
  String cancelLabel = 'キャンセル',
  bool barrierDismissible = true,
}) {
  // 3つを1行に収めるため、2ボタンのダイアログより余白とボタン間隔を詰める
  // （幅360の端末で、ダイアログの内側は278px。3つの文言とこの余白・間隔で約260px）
  const padding = EdgeInsets.symmetric(horizontal: 10);
  const minimumSize = Size(0, 32);

  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: Colors.black54,
    builder: (BuildContext context) {
      return _AppDialog(
        title: title,
        message: message,
        actionSpacing: 8,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            style: TextButton.styleFrom(padding: padding, minimumSize: minimumSize),
            child: MyCustomText(
              text: cancelLabel,
              textColor: DesignTokens.colorSemanticActionPrimary,
            ),
          ),
          OutlinedButton(
            onPressed: () => Navigator.of(context).pop(secondaryValue),
            style: OutlinedButton.styleFrom(
              foregroundColor: DesignTokens.colorSemanticActionPrimary,
              side: const BorderSide(color: DesignTokens.colorSemanticActionPrimary, width: 0.8),
              padding: padding,
              minimumSize: minimumSize,
            ),
            child: MyCustomText(
              text: secondaryLabel,
              textColor: DesignTokens.colorSemanticActionPrimary,
            ),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(primaryValue),
            style: FilledButton.styleFrom(
              backgroundColor: DesignTokens.colorSemanticActionPrimary,
              padding: padding,
              minimumSize: minimumSize,
            ),
            child: MyCustomText(
              text: primaryLabel,
              textColor: DesignTokens.colorSemanticActionOnPrimary,
            ),
          ),
        ],
      );
    },
  );
}

/// 通知ダイアログ（OK の1ボタン）を表示する共通部品。閉じると完了する。
Future<void> showAppAlertDialog(
  BuildContext context, {
  required String title,
  String? message,
  Widget? content,
  String okLabel = 'OK',
}) {
  return showDialog<void>(
    context: context,
    barrierColor: Colors.black54,
    builder: (BuildContext context) {
      return _AppDialog(
        title: title,
        message: message,
        content: content,
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            style: FilledButton.styleFrom(
              backgroundColor: DesignTokens.colorSemanticActionPrimary,
              padding: const EdgeInsets.symmetric(horizontal: 25),
              minimumSize: const Size(0, 32),
            ),
            child: MyCustomText(
              text: okLabel,
              textColor: DesignTokens.colorSemanticActionOnPrimary,
            ),
          ),
        ],
      );
    },
  );
}

class _AppDialog extends StatelessWidget {
  const _AppDialog({
    required this.title,
    required this.actions,
    this.message,
    this.content,
    this.actionSpacing = 15,
  });

  final String title;
  final String? message;
  final Widget? content;
  final List<Widget> actions;

  /// ボタン同士の間隔
  final double actionSpacing;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 25, vertical: 30),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MyCustomText(text: title, fontSize: 20, fontWeight: FontWeight.bold, softwrap: true),
            if (message != null) ...[
              const SizedBox(height: 8),
              MyCustomText(text: message!, fontSize: 14, softwrap: true),
            ],
            if (content != null) ...[const SizedBox(height: 8), content!],
            const SizedBox(height: 16),
            // 幅が足りないときは次の行へ折り返す（Row だと溢れる）。右寄せのため全幅を取る
            SizedBox(
              width: double.infinity,
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: actionSpacing,
                runSpacing: 8,
                children: actions,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
