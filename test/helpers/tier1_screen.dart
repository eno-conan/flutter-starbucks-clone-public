import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

// Tier1（デバイス不要の Widget テスト）で画面 1 枚を描画するためのヘルパー。
//
// Issue #934 ステップ4「Tier1 への降格」で、統合テストから降ろしてきた画面テストが使う。
// 元の統合テストは実機前提で AppInitializer.initializeApp()（実 Firebase / Supabase）を
// 呼んでいたが、Tier1 ではどちらも初期化しない。

/// 既定の論理サイズ（縦長スマートフォン相当）。
///
/// Widget テストの既定は 800x600 の横長で、実機と大きく異なるレイアウトになる。
/// 降格前の統合テストは実機で動いていたので、縦長で描画して条件を揃える。
const Size defaultPhoneSize = Size(390, 844);

/// [screen] を最小構成のアプリとして描画する。
///
/// ## なぜ AppRouter.routes を使わないのか
///
/// 統合テスト側は `GoRouter(initialLocation: ..., routes: AppRouter.routes)` を組み立て、
/// `StatefulShellRoute` 経由で `ScaffoldWithCustomNavBar` ごと描画している。
/// このシェルは `initState` の postFrameCallback で `FirebasePerformance.instance` を
/// 参照するため、Firebase を初期化していない Widget テストでは必ず落ちる。
///
/// Tier1 が検証したいのは「画面 1 枚の描画内容」であってボトムナビとの結線ではないので、
/// ここでは対象画面だけを持つ最小の GoRouter を組む。シェルとの結線は Tier2（実機・エミュレータ）に残す。
///
/// `MaterialApp`（`home:`）ではなく `MaterialApp.router` を使うのは、画面側が
/// `context.push` / `context.pop` を使うため。タップしない限り呼ばれないが、
/// `InheritedGoRouter` が無い状態で描画するのは本番と乖離する。
///
/// [overrides] には、その画面が実際に読む Provider だけを渡す。
/// Supabase / Firebase / sqflite に到達する Provider を残すと、
/// プラットフォームチャネルが無い Widget テストでは落ちる。
Future<void> pumpScreen(
  WidgetTester tester,
  Widget screen, {
  List<Override> overrides = const <Override>[],
  Size size = defaultPhoneSize,
  double devicePixelRatio = 3.0,
}) async {
  tester.view.physicalSize = size * devicePixelRatio;
  tester.view.devicePixelRatio = devicePixelRatio;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp.router(
        routerConfig: GoRouter(
          routes: <RouteBase>[GoRoute(path: '/', builder: (context, state) => screen)],
        ),
      ),
    ),
  );
}
