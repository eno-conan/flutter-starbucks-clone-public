import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/order_limits.dart';
import 'package:testingapp/core/models/cart_detail.dart';
import 'package:testingapp/core/models/product_detail.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/order/conversational_order_entry_section.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/order/product_sections.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/product_selected/add_to_cart_button.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/product_selected/common_widgets.dart';

import '../../../helpers/tier1_screen.dart';

/// 期待する挙動（Issue #1262）: 1 回の注文は合計 10 点まで。
/// 上限のとき、追加のボタンは表示したまま押せなくし、「残高が不足しています」と同じ形で
/// 「オーダーは10点まででお願いします。」を出す。10 点未満では今までどおり押せて、警告は出ない。
const String _limitMessage = 'オーダーは10点まででお願いします。';

/// 狭い端末（`responsive-design-guidelines.md` の 360px）。
const Size _narrowPhoneSize = Size(360, 640);

CartDetail _detail(int itemIndex, int count) => CartDetail(
  itemIndex: itemIndex,
  productId: 1,
  temperatureTypeId: 1,
  sizeId: 1,
  count: count,
  subtotalWithoutTax: 500 * count,
  productName: 'ドリップコーヒー',
);

void main() {
  group('数量の「＋」', () {
    testWidgets('上限でないときは押せる', (tester) async {
      var plusTapped = 0;
      await pumpScreen(
        tester,
        Scaffold(
          body: CountSelector(count: 1, minusCount: () {}, plusCount: () => plusTapped++),
        ),
      );

      await tester.tap(find.byIcon(Icons.add_circle_outline));
      expect(plusTapped, 1, reason: '上限でなければ「＋」で数量が増える');
    });

    testWidgets('上限のときは表示されたまま押せない', (tester) async {
      var plusTapped = 0;
      await pumpScreen(
        tester,
        Scaffold(
          body: CountSelector(
            count: 10,
            minusCount: () {},
            plusCount: () => plusTapped++,
            canIncrement: false,
          ),
        ),
      );

      expect(find.byIcon(Icons.add_circle_outline), findsOneWidget, reason: '非活性でも表示は残す');
      await tester.tap(find.byIcon(Icons.add_circle_outline), warnIfMissed: false);
      expect(plusTapped, 0, reason: '上限では数量が増えない');
      final button = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.add_circle_outline),
      );
      expect(button.onPressed, isNull, reason: '非活性（onPressed が null）');
    });
  });

  group('「決定する」ボタン', () {
    final product = ProductDetail(
      id: 1,
      name: 'ドリップコーヒー',
      description: '',
      temperatureTypeList: const ['HOT'],
      sizeList: const ['Tall'],
      price: const [500],
      temperatureTypeIds: const [1],
      sizeIds: const [1],
    );

    Future<FloatingActionButton> pumpButton(WidgetTester tester, {required bool enabled}) async {
      await pumpScreen(
        tester,
        Scaffold(
          body: AddToCartButton(
            product: product,
            selectedHotIcedIndex: 0,
            selectedSizeIndex: 0,
            selectedCount: 1,
            enabled: enabled,
          ),
        ),
      );
      expect(find.text('決定する'), findsOneWidget, reason: '非活性でも表示は残す');
      return tester.widget<FloatingActionButton>(find.byType(FloatingActionButton));
    }

    testWidgets('上限を超えないときは押せる', (tester) async {
      final button = await pumpButton(tester, enabled: true);
      expect(button.onPressed, isNotNull);
    });

    testWidgets('上限を超えるときは表示されたまま押せない', (tester) async {
      final button = await pumpButton(tester, enabled: false);
      expect(button.onPressed, isNull);
    });
  });

  group('カート画面の「商品を追加する」', () {
    testWidgets('9 点では押せて、警告は出ない', (tester) async {
      await pumpScreen(
        tester,
        Scaffold(
          body: CustomScrollView(
            slivers: [
              SelectedProductSection(
                cart: null,
                cartDetailsData: [_detail(0, 4), _detail(1, 5)],
                onRefreshCart: () async {},
              ),
            ],
          ),
        ),
      );

      final tile = tester.widget<InkWell>(
        find.descendant(
          of: find.byType(MaterialGoSelectProductWhenProductIsNotEmpty),
          matching: find.byType(InkWell),
        ),
      );
      expect(tile.onTap, isNotNull, reason: '合計 9 点なら、もう 1 点は追加できる');
      expect(find.text(_limitMessage), findsNothing, reason: '10 点未満では警告を出さない');
    });

    testWidgets('合計 10 点では表示されたまま押せず、警告が出る', (tester) async {
      await pumpScreen(
        tester,
        Scaffold(
          body: CustomScrollView(
            slivers: [
              SelectedProductSection(
                cart: null,
                cartDetailsData: [_detail(0, 4), _detail(1, 6)],
                onRefreshCart: () async {},
              ),
            ],
          ),
        ),
      );

      expect(find.text('商品を追加する'), findsOneWidget, reason: '非活性でも表示は残す');
      final tile = tester.widget<InkWell>(
        find.descendant(
          of: find.byType(MaterialGoSelectProductWhenProductIsNotEmpty),
          matching: find.byType(InkWell),
        ),
      );
      expect(tile.onTap, isNull, reason: '合計 10 点では商品を追加できない');
      expect(find.text(_limitMessage), findsOneWidget, reason: '押せない理由を画面に出す');
      expect(find.byIcon(Icons.warning), findsOneWidget);
    });

    testWidgets('幅 360px でも、警告が溢れず画面の幅に収まる', (tester) async {
      await pumpScreen(
        tester,
        Scaffold(
          body: CustomScrollView(
            slivers: [
              SelectedProductSection(
                cart: null,
                cartDetailsData: [_detail(0, 4), _detail(1, 6)],
                onRefreshCart: () async {},
              ),
            ],
          ),
        ),
        size: _narrowPhoneSize,
      );

      expect(tester.takeException(), isNull, reason: '狭い端末で RenderFlex の溢れが出ない');
      expect(find.text(_limitMessage), findsOneWidget);
      expect(
        tester.getRect(find.text(_limitMessage)).right,
        lessThanOrEqualTo(_narrowPhoneSize.width),
        reason: '警告の文が画面の右端で切れない',
      );
    });
  });

  group('商品選択画面の判定（カート内の点数 + 選択数量）', () {
    test('カートが空なら、10 点目まで増やせて、10 点をカートに入れられること', () {
      expect(canIncreaseSelectedCount(cartItemCount: 0, selectedCount: 9), isTrue);
      expect(canIncreaseSelectedCount(cartItemCount: 0, selectedCount: 10), isFalse);
      expect(canAddSelectedCountToCart(cartItemCount: 0, selectedCount: 10), isTrue);
      expect(canAddSelectedCountToCart(cartItemCount: 0, selectedCount: 11), isFalse);
    });

    test('カートに 9 点あるなら、あと 1 点だけ入れられること', () {
      expect(canIncreaseSelectedCount(cartItemCount: 9, selectedCount: 1), isFalse);
      expect(canAddSelectedCountToCart(cartItemCount: 9, selectedCount: 1), isTrue);
    });

    test('カートが 10 点なら、1 点も入れられないこと', () {
      expect(canIncreaseSelectedCount(cartItemCount: 10, selectedCount: 1), isFalse);
      expect(canAddSelectedCountToCart(cartItemCount: 10, selectedCount: 1), isFalse);
    });
  });

  group('チャット注文の導線', () {
    Future<InkWell> pumpEntry(
      WidgetTester tester, {
      required bool enabled,
      Size size = defaultPhoneSize,
    }) async {
      await pumpScreen(
        tester,
        Scaffold(
          body: CustomScrollView(slivers: [ConversationalOrderEntrySection(enabled: enabled)]),
        ),
        size: size,
      );
      expect(find.text('チャットで注文する（試験中）'), findsOneWidget, reason: '非活性でも表示は残す');
      return tester.widget<InkWell>(find.byType(InkWell));
    }

    testWidgets('カートが上限に達していないときは押せて、警告は出ない', (tester) async {
      final tile = await pumpEntry(tester, enabled: true);
      expect(tile.onTap, isNotNull);
      expect(find.text(_limitMessage), findsNothing);
    });

    testWidgets('カートが上限に達しているときは表示されたまま押せず、警告が出る', (tester) async {
      final tile = await pumpEntry(tester, enabled: false);
      expect(tile.onTap, isNull);
      expect(find.text(_limitMessage), findsOneWidget);
    });

    testWidgets('幅 360px でも、警告が溢れず画面の幅に収まる', (tester) async {
      await pumpEntry(tester, enabled: false, size: _narrowPhoneSize);

      expect(tester.takeException(), isNull, reason: '狭い端末で RenderFlex の溢れが出ない');
      expect(find.text(_limitMessage), findsOneWidget);
      expect(
        tester.getRect(find.text(_limitMessage)).right,
        lessThanOrEqualTo(_narrowPhoneSize.width),
        reason: '警告の文が画面の右端で切れない',
      );
    });
  });
}
