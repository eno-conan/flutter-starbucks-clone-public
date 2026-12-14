import 'package:flutter/material.dart';

import 'design_tokens.g.dart';

///カラーパレット
///https://medium.com/@kanellopoulos.leo/a-simple-way-to-organize-your-styles-themes-in-flutter-a0e7eba5b297
class MyColors {
  //テキスト
  static const greenText = DesignTokens.colorSemanticActionPrimary;
  static const greyText = Color(0xFF969696);
  static const darkGreenText = DesignTokens.colorBrandHouseGreen;
  static const errorMessageText = Color(0xFFD7635B);
  // 背景色
  static const backgroundGrey = DesignTokens.colorSemanticBackgroundCanvas;
  static const backgroundGold = DesignTokens.colorBrandGold;
  // スターポイント
  static const starGaugeColor = DesignTokens.colorBrandGold;
  static const starMarkerColor = Color(0xFFF0E5CF);
  static const starBackGroundColor = Color(0xFFECEBE9);
  // ボタン
  static const fabGreenButton = DesignTokens.colorSemanticActionPrimary;
  static const greenButton = DesignTokens.colorSemanticActionPrimary;
  static const greyButton = Color(0xFFCECDCD);
  static const darkGreenButton = DesignTokens.colorBrandHouseGreen;
  // ヘッダー
  static const circularProgressIndicatorColor =
      DesignTokens.colorSemanticActionPrimary; // 読み込み時のLoading表示
  static const relatedRewardsHeaderColor =
      DesignTokens.colorBrandHouseGreen; //スターリワード関連Widgetのヘッダー色
  static const headerLeadingIcon = Color(0xFF6C6C6C); //ヘッダーの戻る・閉じるアイコン色
  //区切り線
  static const horizontalDivider = Color(0xFFC2C2C2); //区切り線（セクション区切り用）
  static const settingDivider = Color(0xFFE1E1E1); //区切り線の色（設定画面）
  static const boxShadow = Color(0xFFEBEBEB);
  // ログインフォーム
  static const loginFormField = DesignTokens.colorSemanticActionPrimary;
  static const textFieldFill = MyColors.boxShadow;
  static const textFieldborderSide = Color(0xFFD5D5D5);
  static const textFieldLabel = Color(0x8F8F9492);
}
