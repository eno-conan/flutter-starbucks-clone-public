import 'package:flutter/material.dart';

import '../../constants/text_scale.dart';

/// 端末の文字サイズ設定を、[maxTextScaleFactor] までに抑える。
///
/// `MaterialApp` の `builder` で使い、画面・ダイアログのすべてに適用する。
class AppTextScaleLimit extends StatelessWidget {
  const AppTextScaleLimit({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MediaQuery.withClampedTextScaling(maxScaleFactor: maxTextScaleFactor, child: child);
  }
}
