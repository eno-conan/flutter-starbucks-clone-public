// GENERATED CODE - DO NOT MODIFY BY HAND.
// Source: design/tokens.json
// Regenerate: dart run tool/gen_design_tokens.dart

import 'package:flutter/material.dart';

/// デザイントークン。値を変えるときは `design/tokens.json` を編集して再生成する。
abstract final class DesignTokens {
  /// `color.brand.starbucksGreen` — プライマリブランドカラー
  static const Color colorBrandStarbucksGreen = Color(0xFF006241);

  /// `color.brand.greenAccent` — アクセント(主要ボタン・FAB の塗り)
  static const Color colorBrandGreenAccent = Color(0xFF00754A);

  /// `color.brand.houseGreen` — ダークグリーン。重厚感を出したい背景
  static const Color colorBrandHouseGreen = Color(0xFF1E3932);

  /// `color.brand.greenUplift` — houseGreen の明るい派生
  static const Color colorBrandGreenUplift = Color(0xFF2B5148);

  /// `color.brand.greenLight` — 薄いグリーン背景
  static const Color colorBrandGreenLight = Color(0xFFD4E9E2);

  /// `color.brand.gold` — Rewards のステータス・特典の演出に限定して使う
  static const Color colorBrandGold = Color(0xFFCBA258);

  /// `color.neutral.warm` — ページキャンバス(温かみのあるクリーム)
  static const Color colorNeutralWarm = Color(0xFFF2F0EB);

  /// `color.neutral.ceramic` — オフホワイト。立体感・セクション区切り
  static const Color colorNeutralCeramic = Color(0xFFEDEBE9);

  /// `color.neutral.white`
  static const Color colorNeutralWhite = Color(0xFFFFFFFF);

  /// `color.semantic.background.canvas`
  static const Color colorSemanticBackgroundCanvas = Color(0xFFF2F0EB);

  /// `color.semantic.background.surface`
  static const Color colorSemanticBackgroundSurface = Color(0xFFFFFFFF);

  /// `color.semantic.background.section`
  static const Color colorSemanticBackgroundSection = Color(0xFFEDEBE9);

  /// `color.semantic.background.inverse`
  static const Color colorSemanticBackgroundInverse = Color(0xFF1E3932);

  /// `color.semantic.background.subtle` — 薄いグレー背景(F4F4F4 / F0F0F0 を統合)
  static const Color colorSemanticBackgroundSubtle = Color(0xFFF4F4F4);

  /// `color.semantic.border.default` — 表・リストの区切り線
  static const Color colorSemanticBorderDefault = Color(0xFFD8D8D8);

  /// `color.semantic.border.subtle` — ヘッダー下線・薄い区切り(E0E0E0 / E6E6E6 / E7E5E5 を統合)
  static const Color colorSemanticBorderSubtle = Color(0xFFE0E0E0);

  /// `color.semantic.action.primary` — 主要ボタン・フォーカス・カーソル・選択中のナビ・アイコン
  static const Color colorSemanticActionPrimary = Color(0xFF00754A);

  /// `color.semantic.action.onPrimary`
  static const Color colorSemanticActionOnPrimary = Color(0xFFFFFFFF);

  /// `color.semantic.action.primaryPressed`
  static const Color colorSemanticActionPrimaryPressed = Color(0xFF006241);

  /// `color.semantic.text.primary`
  static const Color colorSemanticTextPrimary = Color(0xFF1E3932);

  /// `color.semantic.text.onInverse`
  static const Color colorSemanticTextOnInverse = Color(0xFFFFFFFF);

  /// `color.semantic.text.onInverseMuted` — 濃い緑背景の上の補助テキスト
  static const Color colorSemanticTextOnInverseMuted = Color(0xFF4F645F);

  /// `color.semantic.text.secondary` — 補足説明(6D6D6D / 5F5F5F を統合)
  static const Color colorSemanticTextSecondary = Color(0xFF6D6D6D);

  /// `color.semantic.text.muted` — 非選択タブ・注釈(848484 / 8A8A8A / 8B8B8B / 939191 / 9B9B9B を統合)
  static const Color colorSemanticTextMuted = Color(0xFF8A8A8A);

  /// `color.semantic.text.disabled` — 無効・プレースホルダー(A4A4A4 / B1B1B1 / 999999 を統合)
  static const Color colorSemanticTextDisabled = Color(0xFFA4A4A4);

  /// `color.semantic.text.link`
  static const Color colorSemanticTextLink = Color(0xFF00754A);

  /// `color.semantic.state.splash` — InkWell のタップ波紋(greenAccent の約19%透過)。値は RRGGBBAA
  static const Color colorSemanticStateSplash = Color(0x3000754A);

  /// `color.semantic.reward.accent`
  static const Color colorSemanticRewardAccent = Color(0xFFCBA258);

  /// `color.semantic.reward.surface` — リワード画面のカード背景
  static const Color colorSemanticRewardSurface = Color(0xFFF9F1E4);

  /// `typography.fontSize.display` — 50〜80px の範囲で用途により調整
  static const double typographyFontSizeDisplay = 50.0;

  /// `typography.fontSize.h1`
  static const double typographyFontSizeH1 = 24.0;

  /// `typography.fontSize.body`
  static const double typographyFontSizeBody = 16.0;

  /// `typography.fontSize.small`
  static const double typographyFontSizeSmall = 14.0;

  /// `radius.pill` — 主要ボタン(50px 以上でも可)
  static const double radiusPill = 9999.0;

  /// `radius.card`
  static const double radiusCard = 12.0;

  /// `size.fab` — 円形の浮遊ボタン(greenAccent 塗り)
  static const double sizeFab = 56.0;
}
