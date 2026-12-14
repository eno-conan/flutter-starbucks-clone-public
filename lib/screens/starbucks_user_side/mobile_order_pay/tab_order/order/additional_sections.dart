import 'package:flutter/material.dart';

import '../../../../../constants/design_tokens.g.dart';
import '../../../../../shared/widgets/texts/my_custom_text.dart';

/// ペーパーバッグ利用のチェックボックス
///
/// 現状は見た目だけで、チェックの状態は注文内容に反映しない（この画面の中でだけ保持する）。
class CheckBoxPaperBag extends StatefulWidget {
  const CheckBoxPaperBag({super.key});

  @override
  State<CheckBoxPaperBag> createState() => _CheckBoxPaperBagState();
}

class _CheckBoxPaperBagState extends State<CheckBoxPaperBag> {
  bool _usePaperBag = false;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: CheckboxListTile(
        value: _usePaperBag,
        onChanged: (value) => setState(() => _usePaperBag = value ?? false),
        // チェックボックスを文言の左側に置く
        controlAffinity: ListTileControlAffinity.leading,
        activeColor: DesignTokens.colorSemanticActionPrimary,
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        title: const MyCustomText(text: 'ペーパーバッグを利用する'),
      ),
    );
  }
}
