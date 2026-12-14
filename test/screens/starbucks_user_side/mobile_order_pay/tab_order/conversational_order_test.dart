import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/order_type.dart';
import 'package:testingapp/core/models/conversational_order.dart';
import 'package:testingapp/core/models/product_detail.dart';
import 'package:testingapp/provider/conversational_order_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/conversational_order.dart';

import '../../../../helpers/tier1_screen.dart';

/// チャットで注文する画面の表示（キーボードを開いたときのレイアウト）。
///
/// 選択肢・注文内容・反映ボタンを画面に固定していた頃は、キーボードを開くと
/// 高さが足りずに 80px ほどオーバーフローした。固定するのは注意書き・進行バー・入力欄だけにして、
/// 残りはメッセージの末尾に置いて一緒にスクロールさせている。その回帰を防ぐ。

// 用意した状態をそのまま返す（発話解釈・店舗やカタログの取得は行わない）
class _FixedStateNotifier extends ConversationalOrderNotifier {
  _FixedStateNotifier(this._state);

  final ConversationalOrderState _state;

  @override
  ConversationalOrderState build() => _state;
}

// カート確認まわりを差し替える。反映の依頼（replaceExisting）を記録し、遷移はさせない
class _CartRecordingNotifier extends _FixedStateNotifier {
  _CartRecordingNotifier(super.state, {required this.cartHasItems, this.cartCount = 1});

  final bool cartHasItems;
  final int cartCount;
  final List<bool> applyCalls = [];

  @override
  Future<int> cartItemCount() async => cartHasItems ? cartCount : 0;

  // 成功時は context.go で遷移するが、最小ルーターに遷移先が無いため false を返して遷移させない
  @override
  Future<bool> applyToCart({required bool replaceExisting}) async {
    applyCalls.add(replaceExisting);
    return false;
  }
}

void main() {
  final cafeLatte = ProductDetail(
    id: 12,
    name: 'カフェラテ',
    description: '',
    temperatureTypeList: const ['HOT', 'ICE'],
    temperatureTypeIds: const [1, 2],
    sizeList: const ['Short', 'Tall', 'Grande', 'GG'],
    sizeIds: const [1, 2, 3, 4],
    price: const [400, 450, 500, 550],
  );

  // 画面に出る部品が最も多い状態：返信が数件、選択肢（曖昧さの選び直し＋次の質問）が多数、
  // 注文内容が全部埋まり、反映ボタンも出ている
  ConversationalOrderState richState() {
    return ConversationalOrderState(
      messages: const [
        ConversationMessage(role: ConversationRole.assistant, text: 'ご注文を伺います。'),
        ConversationMessage(role: ConversationRole.user, text: '新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで'),
        ConversationMessage(
          role: ConversationRole.assistant,
          text: '次の内容で承りました。修正があれば続けて入力してください。',
        ),
      ],
      draft: OrderDraft(
        product: cafeLatte,
        temperatureTypeId: 2,
        temperatureName: 'アイス',
        sizeId: 3,
        sizeName: 'Grande',
        unitPrice: 500,
        quantity: 2,
        storeNumber: '0003',
        storeName: '東京新宿店',
        usage: OrderType.toGo,
      ),
      choices: const ['アイス', 'ホット'],
      quickReplies: const [
        QuickReply(
          label: '前回と同じ：カフェラテ ICE Grande',
          message: '前回と同じ',
          proposal: OrderPatchProposal(productQuery: 'カフェラテ'),
        ),
        QuickReply(
          label: 'カフェラテ',
          message: 'カフェラテ',
          proposal: OrderPatchProposal(productQuery: 'カフェラテ'),
        ),
        QuickReply.pickProduct(),
        QuickReply.pickStore(label: '店舗から選ぶ'),
      ],
    );
  }

  Future<void> pumpChat(
    WidgetTester tester, {
    required Size size,
    double keyboardHeight = 0,
  }) async {
    await pumpScreen(
      tester,
      const MobileOrderConversationalOrder(),
      size: size,
      overrides: [conversationalOrderProvider.overrideWith(() => _FixedStateNotifier(richState()))],
    );
    if (keyboardHeight > 0) {
      // キーボードを開いた状態（論理サイズ × 画面密度 = 物理ピクセル）
      final bottom = keyboardHeight * tester.view.devicePixelRatio;
      tester.view.viewInsets = FakeViewPadding(bottom: bottom);
      addTearDown(tester.view.resetViewInsets);
    }
    await tester.pump();
  }

  group('MobileOrderConversationalOrder', () {
    testWidgets('キーボードを閉じているとき、選択肢・注文内容・反映ボタンが表示されること', (tester) async {
      // Act
      await pumpChat(tester, size: defaultPhoneSize);

      // Assert
      expect(tester.takeException(), isNull);
      expect(find.text('前回と同じ：カフェラテ ICE Grande'), findsOneWidget);
      expect(find.text('ほかの商品を選ぶ'), findsOneWidget);
      expect(find.text('商品：カフェラテ（アイス）'), findsOneWidget);
      expect(find.text('この内容で注文確認へ進む'), findsOneWidget);
    });

    testWidgets('模擬注文の注意書きと、入力内容の送信先（外部の AI サービス）が表示されること', (tester) async {
      // Act
      await pumpChat(tester, size: defaultPhoneSize);

      // Assert
      expect(find.text('模擬注文：試験中の機能です。実際の店舗への発注・課金は行われません。'), findsOneWidget);
      expect(find.text('入力した内容は、解釈のため外部の AI サービス（Anthropic）へ送られます。'), findsOneWidget);
    });

    testWidgets('キーボードを開いても、小さい画面でオーバーフローしないこと', (tester) async {
      // Act: 縦に短い端末（360x640）で、約300pxのキーボードを開く
      await pumpChat(tester, size: const Size(360, 640), keyboardHeight: 300);

      // Assert: オーバーフローは例外として報告されるため、例外が無ければ収まっている
      expect(tester.takeException(), isNull);
      // 入力欄はキーボードの上に残っている
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('キーボードを開いているときも、スクロールすれば反映ボタンまで届くこと', (tester) async {
      // Arrange
      await pumpChat(tester, size: const Size(360, 640), keyboardHeight: 300);
      final listScrollable = find.descendant(
        of: find.byType(ListView),
        matching: find.byType(Scrollable),
      );

      // Act
      await tester.scrollUntilVisible(
        find.text('この内容で注文確認へ進む'),
        100,
        scrollable: listScrollable.first,
      );

      // Assert
      expect(tester.takeException(), isNull);
      expect(find.text('この内容で注文確認へ進む'), findsOneWidget);
    });
  });

  group('注文内容の表示', () {
    testWidgets('商品が決まる前に受けた温度・サイズは、確定値とは別に受付済みとして表示すること', (tester) async {
      // Arrange: 「トールホット2つ」を商品確定前に受けた状態
      await pumpScreen(
        tester,
        const MobileOrderConversationalOrder(),
        overrides: [
          conversationalOrderProvider.overrideWith(
            () => _FixedStateNotifier(
              const ConversationalOrderState(
                messages: [],
                draft: OrderDraft(
                  quantity: 2,
                  temperatureHint: TemperatureHint.hot,
                  sizeHint: 'Tall',
                ),
              ),
            ),
          ),
        ],
      );
      await tester.pump();

      // Assert
      expect(find.text('商品：未指定'), findsOneWidget);
      expect(find.text('温度：ホット（受付済み・商品確定後に反映）'), findsOneWidget);
      expect(find.text('サイズ：Tall（受付済み・商品確定後に反映）'), findsOneWidget);
      expect(find.text('数量：2'), findsOneWidget);
    });

    testWidgets('商品が決まったあとは、受付済みの表示を出さず確定値だけを表示すること', (tester) async {
      await pumpChat(tester, size: defaultPhoneSize);

      expect(find.textContaining('受付済み'), findsNothing);
      expect(find.text('サイズ：Grande'), findsOneWidget);
    });
  });

  group('確認操作', () {
    Future<_CartRecordingNotifier> pumpWithCart(
      WidgetTester tester, {
      required bool cartHasItems,
      int cartCount = 1,
    }) async {
      final notifier = _CartRecordingNotifier(
        richState(),
        cartHasItems: cartHasItems,
        cartCount: cartCount,
      );
      await pumpScreen(
        tester,
        const MobileOrderConversationalOrder(),
        overrides: [conversationalOrderProvider.overrideWith(() => notifier)],
      );
      await tester.pump();
      return notifier;
    }

    Future<void> tapApply(WidgetTester tester) async {
      final button = find.text('この内容で注文確認へ進む');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pumpAndSettle();
    }

    testWidgets('下書きが未完成のときは、注文確認へ進むボタンを出さないこと', (tester) async {
      // Arrange
      await pumpScreen(
        tester,
        const MobileOrderConversationalOrder(),
        overrides: [
          conversationalOrderProvider.overrideWith(
            () => _FixedStateNotifier(
              ConversationalOrderState(
                messages: const [],
                draft: OrderDraft(product: cafeLatte),
              ),
            ),
          ),
        ],
      );

      // Act
      await tester.pump();

      // Assert
      expect(find.text('この内容で注文確認へ進む'), findsNothing);
    });

    testWidgets('カートが空のときは確認ダイアログを出さず、追加の指定で反映を依頼すること', (tester) async {
      // Arrange
      final notifier = await pumpWithCart(tester, cartHasItems: false);

      // Act
      await tapApply(tester);

      // Assert
      expect(find.text('カートに商品があります'), findsNothing);
      expect(notifier.applyCalls, [false]);
    });

    testWidgets('カートに商品があるとき、確認ダイアログでキャンセルするとカートへ反映しないこと', (tester) async {
      // Arrange
      final notifier = await pumpWithCart(tester, cartHasItems: true);

      // Act
      await tapApply(tester);
      expect(find.text('カートに商品があります'), findsOneWidget);
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();

      // Assert
      expect(find.text('カートに商品があります'), findsNothing);
      expect(notifier.applyCalls, isEmpty);
    });

    testWidgets('確認ダイアログで置き換えるを選ぶと、置き換えの指定で1回だけ反映を依頼すること', (tester) async {
      // Arrange
      final notifier = await pumpWithCart(tester, cartHasItems: true);

      // Act
      await tapApply(tester);
      await tester.tap(find.text('置き換える'));
      await tester.pumpAndSettle();

      // Assert
      expect(notifier.applyCalls, [true]);
    });

    // 期待する挙動（Issue #1262）: カートの点数 + 追加する数量（下書きは 2 点）が 10 点を超えるなら、
    // 「追加する」は選べず、置き換えるか、やめるかだけを選べる。ちょうど 10 点までなら今までどおり。
    testWidgets('カートが 8 点で 2 点を足して 10 点になるときは、今までの確認ダイアログを出すこと', (tester) async {
      await pumpWithCart(tester, cartHasItems: true, cartCount: 8);

      await tapApply(tester);

      expect(find.text('カートに商品があります'), findsOneWidget);
      expect(find.text('カートの点数が上限を超えます'), findsNothing);
    });

    testWidgets('カートが 9 点で 2 点を足すと 11 点になるときは、上限の案内を出し、追加は選べないこと', (tester) async {
      await pumpWithCart(tester, cartHasItems: true, cartCount: 9);

      await tapApply(tester);

      expect(find.text('カートの点数が上限を超えます'), findsOneWidget);
      expect(find.textContaining('カートは今9点で、2点を追加すると'), findsOneWidget);
      expect(find.text('追加する'), findsNothing, reason: '上限を超える追加は選べない');
      expect(find.text('カートに商品があります'), findsNothing);
    });

    testWidgets('上限の案内でキャンセルすると、カートへ反映しないこと', (tester) async {
      final notifier = await pumpWithCart(tester, cartHasItems: true, cartCount: 9);

      await tapApply(tester);
      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();

      expect(notifier.applyCalls, isEmpty);
    });

    testWidgets('上限の案内で置き換えるを選ぶと、置き換えの指定で反映を依頼すること', (tester) async {
      final notifier = await pumpWithCart(tester, cartHasItems: true, cartCount: 9);

      await tapApply(tester);
      await tester.tap(find.text('置き換える'));
      await tester.pumpAndSettle();

      expect(notifier.applyCalls, [true]);
    });
  });
}
