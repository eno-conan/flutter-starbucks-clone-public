import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show User;
import 'package:testingapp/constants/order_type.dart';
import 'package:testingapp/core/models/conversational_order.dart';
import 'package:testingapp/core/models/mobile_order_completion.dart';
import 'package:testingapp/core/models/mobile_order_history.dart';
import 'package:testingapp/core/models/product_detail.dart';
import 'package:testingapp/core/models/store_mobile_order.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/conversational_order_provider.dart';
import 'package:testingapp/provider/location_state_provider.dart';
import 'package:testingapp/provider/mobile_order_selected_store_provider.dart';
import 'package:testingapp/provider/order_settlement_provider.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/conversational_order_service.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/order_assistant_gateway.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/order_draft_resolver.dart';

class _MockConversationalOrderService extends Mock implements ConversationalOrderService {}

// 位置情報（プラットフォームの呼び出し）を使わず、指定した現在地を返す
class _FakeLocationNotifier extends LocationNotifier {
  _FakeLocationNotifier(this._position);

  final Position? _position;

  @override
  LocationState build() => LocationState(position: _position);
}

// 決済の結果だけを外から設定できる（実際の決済処理を呼ばない）
class _FakeOrderSettlementNotifier extends OrderSettlementNotifier {
  void succeed() {
    state = OrderSettlementSuccess(
      MobileOrderCompletion(storeNumber: '0003', pickupNumber: '1', storeName: '', address: ''),
    );
  }
}

User _user(String id) {
  return User(
    id: id,
    appMetadata: const {},
    userMetadata: const {},
    aud: 'authenticated',
    createdAt: '2026-01-01T00:00:00Z',
  );
}

class _FakeOrderDraft extends Fake implements OrderDraft {}

class _FakeStoreMobileOrder extends Fake implements StoreMobileOrder {}

// 用意した解釈結果を順に返す発話解釈（モデルを呼ばない）
//
// 変更案だけを渡したときは、意図が注文（order）の解釈結果として返す。
// [gate] を設定すると、完了させるまで応答を返さない（処理中の状態を作るため）。
// [calls] は発話解釈が呼ばれた回数（選択肢のタップが発話解釈を通らないことの確認用）。
// [contexts] は発話解釈に渡された文脈（会話履歴などの確認用）。
class _ScriptedOrderAssistantGateway implements OrderAssistantGateway {
  _ScriptedOrderAssistantGateway(List<OrderPatchProposal> script)
    : _script = [for (final proposal in script) OrderInterpretation(proposal: proposal)];

  _ScriptedOrderAssistantGateway.interpretations(this._script);

  final List<OrderInterpretation> _script;
  int _next = 0;
  int calls = 0;
  final List<OrderAssistantContext> contexts = [];
  Completer<void>? gate;

  @override
  Future<OrderInterpretation> interpret({
    required String text,
    required OrderAssistantContext context,
  }) async {
    calls++;
    contexts.add(context);
    final pending = gate;
    if (pending != null) {
      await pending.future;
    }
    return _script[_next++];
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

  const catalog = OrderCatalog(
    products: [CatalogProduct(id: 12, name: 'カフェラテ', category: 'ラテ')],
    stores: [
      CatalogStore(storeNumber: '0003', storeName: '東京新宿店'),
      CatalogStore(storeNumber: '0002', storeName: '仙台駅前店'),
    ],
  );

  // 1発話で全項目が揃う変更案（ICE / Grande / 2個 / 新宿店 / 持ち帰り）
  const fullOrder = OrderPatchProposal(
    productQuery: 'カフェラテ',
    temperature: TemperatureHint.ice,
    sizeName: 'Grande',
    quantity: 2,
    storeQuery: '新宿',
    usage: OrderType.toGo,
  );
  const changeToHot = OrderPatchProposal(temperature: TemperatureHint.hot);
  const changeQuantity = OrderPatchProposal(quantity: 3);
  const productOnly = OrderPatchProposal(productQuery: 'カフェラテ');

  late _MockConversationalOrderService service;
  late _ScriptedOrderAssistantGateway gateway;
  late ProviderContainer container;
  late StreamController<User?> authEvents;

  MobileOrderHistoryItem historyItem() {
    return MobileOrderHistoryItem(
      productId: 12,
      productName: 'カフェラテ',
      sizeId: 3,
      sizeName: 'Grande',
      temperatureTypeId: 2,
      temperatureTypeName: 'ICE',
      count: 1,
      subtotalWithoutTax: 500,
    );
  }

  // 前回の注文（カフェラテ ICE Grande を東京新宿店でお持ち帰り）
  MobileOrderHistory lastOrder() {
    return MobileOrderHistory(
      orderId: 'order-1',
      usage: 2,
      createdAt: DateTime.utc(2026, 10),
      storeNumber: '0003',
      storeName: '東京新宿店',
      storeAddress: '',
      pickupNumber: '1',
      priceWithoutTax: 500,
      priceWithTax: 540,
      paymentMethod: 'card',
      items: [historyItem()],
    );
  }

  final shinjuku = StoreMobileOrder(storeNumber: '0003', storeName: '東京新宿店');
  final sendai = StoreMobileOrder(storeNumber: '0002', storeName: '仙台駅前店');

  setUpAll(() {
    registerFallbackValue(_FakeOrderDraft());
    registerFallbackValue(_FakeStoreMobileOrder());
  });

  setUp(() {
    authEvents = StreamController<User?>();
    addTearDown(authEvents.close);
    service = _MockConversationalOrderService();
    when(() => service.canOrderAt(any())).thenReturn(true);
    when(() => service.loadCatalog()).thenAnswer((_) async => catalog);
    when(() => service.loadProductDetail(12)).thenAnswer((_) async => cafeLatte);
    when(() => service.applyDraftToCart(any(), replaceExisting: false)).thenAnswer((_) async {});
  });

  // 履歴・店舗は画面を開いた時点で取得されるため、コンテナを作る前に用意する
  ConversationalOrderNotifier startOrder(
    List<OrderPatchProposal> script, {
    List<MobileOrderHistory> history = const [],
    List<StoreMobileOrder> stores = const [],
    bool historyFails = false,
    Position? position,
    bool keepSubscribed = true,
    List<OrderInterpretation>? interpretations,
  }) {
    when(
      () => service.loadOrderHistory(),
    ).thenAnswer((_) async => historyFails ? throw Exception('history failed') : history);
    when(
      () => service.loadStoreCandidates(),
    ).thenAnswer((_) async => StoreCandidates(stores: stores, favoriteStoreNumbers: const {}));
    gateway = interpretations == null
        ? _ScriptedOrderAssistantGateway(script)
        : _ScriptedOrderAssistantGateway.interpretations(interpretations);
    container = ProviderContainer(
      overrides: [
        conversationalOrderServiceProvider.overrideWithValue(service),
        orderAssistantGatewayProvider.overrideWithValue(gateway),
        locationProvider.overrideWith(() => _FakeLocationNotifier(position)),
        authStateProvider.overrideWith((ref) => authEvents.stream),
        orderSettlementProvider.overrideWith(_FakeOrderSettlementNotifier.new),
      ],
    );
    addTearDown(container.dispose);
    if (keepSubscribed) {
      container.listen(conversationalOrderProvider, (_, _) {});
    }
    return container.read(conversationalOrderProvider.notifier);
  }

  OrderDraft currentDraft() => container.read(conversationalOrderProvider).draft;

  // 追加／置き換えのどちらの指定でも、カートへ反映されていないこと
  void verifyCartNeverApplied() {
    verifyNever(() => service.applyDraftToCart(any(), replaceExisting: false));
    verifyNever(() => service.applyDraftToCart(any(), replaceExisting: true));
  }

  // カートへ反映された下書きを、反映された順に返す
  List<OrderDraft> appliedDrafts() {
    return verify(
      () => service.applyDraftToCart(captureAny(), replaceExisting: false),
    ).captured.cast<OrderDraft>();
  }

  group('ConversationalOrderNotifier', () {
    group('send', () {
      test('全項目が揃っても、利用者の操作なしにはカートへ反映しないこと', () async {
        // Arrange
        final notifier = startOrder([fullOrder]);

        // Act
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

        // Assert
        expect(currentDraft().isReady, isTrue);
        verifyCartNeverApplied();
      });
    });

    group('applyToCart', () {
      test('下書きが未完成の間は反映せず、falseを返すこと', () async {
        // Arrange
        final notifier = startOrder([productOnly]);
        await notifier.send('カフェラテ');
        expect(currentDraft().isReady, isFalse);

        // Act
        final applied = await notifier.applyToCart(replaceExisting: false);

        // Assert
        expect(applied, isFalse);
        verifyCartNeverApplied();
      });

      test('確認操作で、その時点の下書きがカタログ照合済みのIDでカートへ反映されること', () async {
        // Arrange
        final notifier = startOrder([fullOrder]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

        // Act
        final applied = await notifier.applyToCart(replaceExisting: false);

        // Assert
        expect(applied, isTrue);
        final draft = appliedDrafts().single;
        expect(draft.productId, 12);
        expect(draft.temperatureTypeId, 2);
        expect(draft.sizeId, 3);
        expect(draft.quantity, 2);
        expect(draft.storeNumber, '0003');
      });

      test('反映前に内容を変えても自動では反映されず、確認操作では変更後の内容が反映されること', () async {
        // Arrange
        final notifier = startOrder([fullOrder, changeToHot]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

        // Act
        await notifier.send('やっぱりホットで');

        // Assert: 内容は変わったが、利用者が操作するまでカートは変わらない
        expect(currentDraft().temperatureName, 'ホット');
        verifyCartNeverApplied();

        // Act: 変更後の内容で改めて確認操作をする
        final applied = await notifier.applyToCart(replaceExisting: false);

        // Assert
        expect(applied, isTrue);
        expect(appliedDrafts().single.temperatureTypeId, 1);
      });

      test('反映後に新しい下書きを作っても、利用者が再度操作するまで追加の反映をしないこと', () async {
        // Arrange: 反映後は新しい下書きから始まるため、店舗・利用方法以外をもう一度指定する
        const secondOrder = OrderPatchProposal(
          productQuery: 'カフェラテ',
          temperature: TemperatureHint.ice,
          sizeName: 'Grande',
          quantity: 3,
        );
        final notifier = startOrder([fullOrder, secondOrder]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        await notifier.applyToCart(replaceExisting: false);

        // Act
        await notifier.send('アイスのカフェラテをグランデで3つ');

        // Assert: 反映は最初の1回だけで、新しい下書きにだけ入る
        expect(currentDraft().quantity, 3);
        expect(currentDraft().isReady, isTrue);
        // （verify は照合済みの呼び出しを消費するため、段階ごとに取り出す）
        expect(appliedDrafts().map((d) => d.quantity), [2]);

        // Act: 再度の確認操作
        await notifier.applyToCart(replaceExisting: false);

        // Assert
        expect(appliedDrafts().map((d) => d.quantity), [3]);
      });

      test('発話の処理中は反映しないこと', () async {
        // Arrange
        final notifier = startOrder([fullOrder, changeToHot]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        gateway.gate = Completer<void>();
        final pending = notifier.send('やっぱりホットで');

        // Act
        final applied = await notifier.applyToCart(replaceExisting: false);

        // Assert
        expect(applied, isFalse);
        verifyCartNeverApplied();

        gateway.gate!.complete();
        await pending;
      });

      test('反映に失敗した場合はfalseを返し、下書きを保持して再試行できること', () async {
        // Arrange
        final notifier = startOrder([fullOrder]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        when(
          () => service.applyDraftToCart(any(), replaceExisting: false),
        ).thenAnswer((_) async => throw Exception('cart update failed'));

        // Act
        final applied = await notifier.applyToCart(replaceExisting: false);

        // Assert
        expect(applied, isFalse);
        final state = container.read(conversationalOrderProvider);
        expect(state.draft.isReady, isTrue);
        expect(state.isProcessing, isFalse);
      });

      test('置き換えを選んだ確認操作では、置き換えの指定で1回だけ反映されること', () async {
        // Arrange
        when(() => service.applyDraftToCart(any(), replaceExisting: true)).thenAnswer((_) async {});
        final notifier = startOrder([fullOrder]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

        // Act
        final applied = await notifier.applyToCart(replaceExisting: true);

        // Assert
        expect(applied, isTrue);
        final captured = verify(
          () => service.applyDraftToCart(captureAny(), replaceExisting: true),
        ).captured.cast<OrderDraft>();
        expect(captured.single.productId, 12);
        verifyNever(() => service.applyDraftToCart(any(), replaceExisting: false));
      });

      test('確認操作を連続で行っても、反映は1回だけであること', () async {
        // Arrange: 反映を完了させずに止めておく
        final applying = Completer<void>();
        when(
          () => service.applyDraftToCart(any(), replaceExisting: false),
        ).thenAnswer((_) => applying.future);
        final notifier = startOrder([fullOrder]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        final first = notifier.applyToCart(replaceExisting: false);

        // Act: 反映中にもう一度確認操作をする（二重実行を許す回帰でも固まらないよう、先に完了させる）
        final second = notifier.applyToCart(replaceExisting: false);
        applying.complete();

        // Assert
        expect(await second, isFalse);
        expect(await first, isTrue);
        expect(appliedDrafts().length, 1);
      });

      test('反映中に送った発話は下書きを変えず、反映されるのは押した時点の内容であること', () async {
        // Arrange
        final applying = Completer<void>();
        when(
          () => service.applyDraftToCart(any(), replaceExisting: false),
        ).thenAnswer((_) => applying.future);
        final notifier = startOrder([fullOrder, changeToHot]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        final messageCount = container.read(conversationalOrderProvider).messages.length;
        final pending = notifier.applyToCart(replaceExisting: false);

        // Act: 反映中に温度の変更を送る（処理中のため無視される）
        await notifier.send('やっぱりホットで');

        // Assert
        expect(gateway.calls, 1);
        final during = container.read(conversationalOrderProvider);
        expect(during.messages.length, messageCount);
        expect(during.draft.temperatureTypeId, 2);
        applying.complete();
        expect(await pending, isTrue);
        final draft = appliedDrafts().single;
        expect(draft.temperatureTypeId, 2);
        expect(draft.temperatureName, 'アイス');
      });

      // 反映前に変える項目ごとの、変更案と、反映された下書きから取り出す値
      final changes =
          <
            String,
            ({OrderPatchProposal patch, Object? Function(OrderDraft) pick, Object? expected})
          >{
            '数量': (patch: changeQuantity, pick: (d) => d.quantity, expected: 3),
            'サイズ': (
              patch: const OrderPatchProposal(sizeName: 'Tall'),
              pick: (d) => d.sizeId,
              expected: 2,
            ),
            '店舗': (
              patch: const OrderPatchProposal(storeQuery: '仙台'),
              pick: (d) => d.storeNumber,
              expected: '0002',
            ),
            '利用方法': (
              patch: const OrderPatchProposal(usage: OrderType.insideStore),
              pick: (d) => d.usage,
              expected: OrderType.insideStore,
            ),
          };
      for (final entry in changes.entries) {
        test('反映前に${entry.key}を変えると自動では反映されず、確認操作では変更後の内容が反映されること', () async {
          // Arrange
          final notifier = startOrder([fullOrder, entry.value.patch]);
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

          // Act
          await notifier.send('やっぱり変更します');

          // Assert: 内容は変わったが、利用者が操作するまでカートは変わらない
          expect(entry.value.pick(currentDraft()), entry.value.expected);
          verifyCartNeverApplied();

          // Act: 変更後の内容で改めて確認操作をする
          final applied = await notifier.applyToCart(replaceExisting: false);

          // Assert
          expect(applied, isTrue);
          expect(entry.value.pick(appliedDrafts().single), entry.value.expected);
        });
      }

      test('完成後に商品を差し替えると未完成に戻り、選び直すまで反映できないこと', () async {
        // Arrange
        final matchaLatte = ProductDetail(
          id: 13,
          name: '抹茶ラテ',
          description: '',
          temperatureTypeList: const ['HOT', 'ICE'],
          temperatureTypeIds: const [1, 2],
          sizeList: const ['Short', 'Tall', 'Grande', 'GG'],
          sizeIds: const [1, 2, 3, 4],
          price: const [420, 470, 520, 570],
        );
        const twoProducts = OrderCatalog(
          products: [
            CatalogProduct(id: 12, name: 'カフェラテ', category: 'ラテ'),
            CatalogProduct(id: 13, name: '抹茶ラテ', category: 'ラテ'),
          ],
          stores: [CatalogStore(storeNumber: '0003', storeName: '東京新宿店')],
        );
        when(() => service.loadCatalog()).thenAnswer((_) async => twoProducts);
        when(() => service.loadProductDetail(13)).thenAnswer((_) async => matchaLatte);
        const swapProduct = OrderPatchProposal(productQuery: '抹茶ラテ');
        const chooseOptions = OrderPatchProposal(
          temperature: TemperatureHint.hot,
          sizeName: 'Tall',
        );
        final notifier = startOrder([fullOrder, swapProduct, chooseOptions]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        expect(currentDraft().isReady, isTrue);

        // Act
        await notifier.send('抹茶ラテにして');

        // Assert: 温度・サイズが未選択に戻り、反映できない
        expect(currentDraft().productId, 13);
        expect(currentDraft().isReady, isFalse);
        expect(await notifier.applyToCart(replaceExisting: false), isFalse);
        verifyCartNeverApplied();

        // Act: 温度・サイズを選び直す
        await notifier.send('ホットのトールで');
        final applied = await notifier.applyToCart(replaceExisting: false);

        // Assert
        expect(applied, isTrue);
        final draft = appliedDrafts().single;
        expect(draft.productId, 13);
        expect(draft.temperatureTypeId, 1);
        expect(draft.sizeId, 2);
      });

      group('反映後の新しい下書き', () {
        const applyGuide = 'カートに反映しました。続けて別の商品を追加できます。商品を教えてください。';
        const addItem = OrderInterpretation(intent: OrderIntent.addItem);

        String lastMessage() => container.read(conversationalOrderProvider).messages.last.text;

        List<String> quickReplyLabels() {
          final replies = container.read(conversationalOrderProvider).quickReplies;
          return replies.map((r) => r.label).toList();
        }

        test('成功すると、商品などを空にして店舗・利用方法だけ引き継ぎ、会話は残して案内を足すこと', () async {
          // Arrange
          final notifier = startOrder([fullOrder]);
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
          final messagesBefore = container.read(conversationalOrderProvider).messages;

          // Act
          final applied = await notifier.applyToCart(replaceExisting: false);

          // Assert
          expect(applied, isTrue);
          final state = container.read(conversationalOrderProvider);
          expect(state.draft.product, isNull);
          expect(state.draft.temperatureTypeId, isNull);
          expect(state.draft.sizeId, isNull);
          expect(state.draft.quantity, 1);
          expect(state.draft.isReady, isFalse);
          expect(state.draft.storeNumber, '0003');
          expect(state.draft.storeName, '東京新宿店');
          expect(state.draft.usage, OrderType.toGo);
          expect(state.messages.length, messagesBefore.length + 1);
          expect(state.messages.take(messagesBefore.length).map((m) => m.text), [
            for (final message in messagesBefore) message.text,
          ]);
          expect(state.messages.last.role, ConversationRole.assistant);
          expect(state.messages.last.text, applyGuide);
          expect(state.choices, isEmpty);
          expect(state.isProcessing, isFalse);
          // 反映済みの下書きを、改めて反映することはできない
          expect(await notifier.applyToCart(replaceExisting: false), isFalse);
          expect(appliedDrafts().length, 1);
        });

        test('履歴を取得できていれば、よく注文する商品と一覧から選ぶ操作を選択肢に出すこと', () async {
          // Arrange
          final notifier = startOrder(
            [fullOrder],
            history: [lastOrder()],
            stores: [shinjuku, sendai],
          );
          await pumpEventQueue();
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

          // Act
          await notifier.applyToCart(replaceExisting: false);

          // Assert: 「前回と同じ」は出さない
          expect(quickReplyLabels(), ['カフェラテ', 'ほかの商品を選ぶ']);
        });

        test('履歴を取得できていなければ、商品の一覧から選ぶ操作だけを選択肢に出すこと', () async {
          // Arrange
          final notifier = startOrder([fullOrder], historyFails: true);
          await pumpEventQueue();
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

          // Act
          await notifier.applyToCart(replaceExisting: false);

          // Assert
          expect(quickReplyLabels(), ['ほかの商品を選ぶ']);
          expect(
            container.read(conversationalOrderProvider).quickReplies.single.opensProductPicker,
            isTrue,
          );
        });

        test('取り消し用の履歴が空になり、反映済みの変更は戻せないこと', () async {
          // Arrange
          final notifier = startOrder(
            const [],
            interpretations: [
              const OrderInterpretation(proposal: fullOrder),
              const OrderInterpretation(intent: OrderIntent.undo),
            ],
          );
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
          await notifier.applyToCart(replaceExisting: false);

          // Act
          await notifier.send('取り消して');

          // Assert
          expect(lastMessage(), startsWith('取り消せる変更はありません。'));
          expect(currentDraft().product, isNull);
          expect(currentDraft().storeNumber, '0003');
        });

        test('失敗したときは、従来どおり下書きと会話を保持して再試行できること', () async {
          // Arrange
          final notifier = startOrder([fullOrder]);
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
          final messagesBefore = container.read(conversationalOrderProvider).messages.length;
          when(
            () => service.applyDraftToCart(any(), replaceExisting: false),
          ).thenAnswer((_) async => throw Exception('cart update failed'));

          // Act
          final applied = await notifier.applyToCart(replaceExisting: false);

          // Assert
          expect(applied, isFalse);
          final state = container.read(conversationalOrderProvider);
          expect(state.draft.isReady, isTrue);
          expect(state.draft.productId, 12);
          expect(state.messages.length, messagesBefore);
          expect(state.messages.last.text, isNot(applyGuide));

          // Act: 再試行
          when(
            () => service.applyDraftToCart(any(), replaceExisting: false),
          ).thenAnswer((_) async {});
          final retried = await notifier.applyToCart(replaceExisting: false);

          // Assert
          expect(retried, isTrue);
          expect(lastMessage(), applyGuide);
        });

        test('反映中にやり直すと、新しい会話に案内を足さないこと', () async {
          // Arrange
          final notifier = startOrder([fullOrder]);
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
          final gate = Completer<void>();
          when(
            () => service.applyDraftToCart(any(), replaceExisting: false),
          ).thenAnswer((_) => gate.future);
          final pending = notifier.applyToCart(replaceExisting: false);

          // Act
          notifier.reset();
          gate.complete();
          final applied = await pending;

          // Assert
          expect(applied, isTrue);
          final state = container.read(conversationalOrderProvider);
          expect(state.messages.length, 1);
          expect(state.messages.last.text, isNot(applyGuide));
        });

        test('反映後に「商品を追加したい」と送ると、追加する商品を聞いて商品の選択肢を出すこと', () async {
          // Arrange
          final notifier = startOrder(
            const [],
            history: [lastOrder()],
            stores: [shinjuku, sendai],
            interpretations: [
              const OrderInterpretation(proposal: fullOrder),
              addItem,
            ],
          );
          await pumpEventQueue();
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
          await notifier.applyToCart(replaceExisting: false);

          // Act
          await notifier.send('商品を追加したい');

          // Assert
          expect(lastMessage(), '追加する商品を教えてください。');
          expect(quickReplyLabels(), ['カフェラテ', 'ほかの商品を選ぶ']);
          expect(currentDraft().product, isNull);
        });

        test('反映後に商品名つきで追加すると、その商品が新しい下書きに入ること', () async {
          // Arrange
          final notifier = startOrder(
            const [],
            interpretations: [
              const OrderInterpretation(proposal: fullOrder),
              const OrderInterpretation(proposal: productOnly, intent: OrderIntent.addItem),
            ],
          );
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
          await notifier.applyToCart(replaceExisting: false);

          // Act
          await notifier.send('あとカフェラテも');

          // Assert
          expect(currentDraft().productId, 12);
          expect(currentDraft().storeNumber, '0003');
          expect(lastMessage(), contains('ホットとアイスのどちらにしますか？'));
        });

        test('反映前の下書きに商品があるときは、下書きを変えずに案内だけを返すこと', () async {
          // Arrange
          final notifier = startOrder(
            const [],
            interpretations: [
              const OrderInterpretation(proposal: fullOrder),
              addItem,
            ],
          );
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
          final before = currentDraft();

          // Act
          await notifier.send('商品を追加したい');

          // Assert
          expect(currentDraft(), same(before));
          expect(lastMessage(), startsWith('1回の注文で選べる商品は1つです。'));
          expect(lastMessage(), contains('下のボタンから注文確認へ進めます。'));
          verifyCartNeverApplied();
        });
      });
    });

    group('会話の保持', () {
      test('誰も購読していない（画面を離れた）状態でも、会話と下書きが残ること', () async {
        // Arrange
        final notifier = startOrder([fullOrder], keepSubscribed: false);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        final messageCount = container.read(conversationalOrderProvider).messages.length;

        // Act: 破棄される機会（イベントの処理）を与える
        await pumpEventQueue();

        // Assert
        final state = container.read(conversationalOrderProvider);
        expect(state.messages.length, messageCount);
        expect(state.draft.isReady, isTrue);
      });

      test('注文が完了したら、会話と下書きが消えること', () async {
        // Arrange
        final notifier = startOrder([fullOrder]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        expect(currentDraft().isReady, isTrue);

        // Act
        (container.read(orderSettlementProvider.notifier) as _FakeOrderSettlementNotifier)
            .succeed();
        await pumpEventQueue();

        // Assert
        final state = container.read(conversationalOrderProvider);
        expect(state.draft.isReady, isFalse);
        expect(state.messages.length, 1);
      });

      test('別の利用者に替わったら会話が消え、同じ利用者のままなら残ること', () async {
        // Arrange
        final notifier = startOrder([fullOrder]);
        authEvents.add(_user('user-a'));
        await pumpEventQueue();
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

        // Act & Assert: 同じ利用者（トークン更新など）・未ログイン扱いでは残る
        authEvents
          ..add(_user('user-a'))
          ..add(null);
        await pumpEventQueue();
        expect(currentDraft().isReady, isTrue);

        // Act & Assert: 別の利用者に替わると消える
        authEvents.add(_user('user-b'));
        await pumpEventQueue();
        expect(currentDraft().isReady, isFalse);
      });
    });

    group('会話履歴', () {
      // 利用者の発話に絞った履歴
      List<String> userTexts(OrderAssistantContext context) {
        return [
          for (final message in context.history)
            if (message.role == ConversationRole.user) message.text,
        ];
      }

      test('最初の発話では、挨拶を含まない空の履歴を渡すこと', () async {
        // Arrange
        final notifier = startOrder([productOnly]);

        // Act
        await notifier.send('カフェラテ');

        // Assert
        expect(gateway.contexts.single.history, isEmpty);
        expect(gateway.contexts.single.categoryNames, ['ラテ']);
      });

      test('履歴は直近3往復（6発言）までで、今回の発話は含まないこと', () async {
        // Arrange
        final notifier = startOrder([
          productOnly,
          changeToHot,
          changeQuantity,
          changeQuantity,
          changeQuantity,
        ]);
        for (var i = 1; i <= 5; i++) {
          // Act
          await notifier.send('発話$i');
        }

        // Assert: 5回目の発話の時点で、履歴は4往復目までのうち直近6発言
        final history = gateway.contexts.last.history;
        expect(history.length, OrderAssistantContext.maxHistoryMessages);
        expect(history.first.role, ConversationRole.user);
        expect(userTexts(gateway.contexts.last), ['発話2', '発話3', '発話4']);
        expect(gateway.contexts[1].history.length, 2);
      });

      test('直前のアシスタント発言に、画面に出ていた選択肢のラベルを添えること', () async {
        // Arrange
        final notifier = startOrder([productOnly, changeToHot]);
        await notifier.send('カフェラテ');

        // Act
        await notifier.send('ホット');

        // Assert
        final history = gateway.contexts.last.history;
        expect(history.last.role, ConversationRole.assistant);
        expect(history.last.text, endsWith('（選択肢：ホット／アイス）'));
        expect(history.first.text, 'カフェラテ');
      });
    });

    group('取り消し', () {
      const undo = OrderInterpretation(intent: OrderIntent.undo);

      String lastMessage() => container.read(conversationalOrderProvider).messages.last.text;

      test('直前の変更を1手戻し、戻した内容を伝えること', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(proposal: productOnly),
            const OrderInterpretation(proposal: OrderPatchProposal(sizeName: 'Grande')),
            undo,
          ],
        );
        await notifier.send('カフェラテ');
        await notifier.send('グランデで');
        expect(currentDraft().sizeName, 'Grande');

        // Act
        await notifier.send('あ、間違えた');

        // Assert
        expect(currentDraft().sizeName, isNull);
        expect(currentDraft().productId, 12);
        expect(lastMessage(), startsWith('直前の変更を取り消しました（サイズ：Grande → 未選択）'));
      });

      test('戻す変更が無くなったら、取り消せない旨を伝えること', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(proposal: productOnly),
            undo,
            undo,
          ],
        );
        await notifier.send('カフェラテ');

        // Act
        await notifier.send('取り消して');
        expect(currentDraft().productId, isNull);
        await notifier.send('取り消して');

        // Assert
        expect(lastMessage(), startsWith('取り消せる変更はありません。'));
        expect(currentDraft().productId, isNull);
      });

      test('変更の無かった発話は取り消しの履歴に積まないこと', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(proposal: productOnly),
            const OrderInterpretation(),
            undo,
          ],
        );
        await notifier.send('カフェラテ');
        await notifier.send('こんにちは');

        // Act
        await notifier.send('取り消して');

        // Assert: 戻るのは「カフェラテ」を決める前
        expect(currentDraft().productId, isNull);
      });

      test('取り消せるのは直近10件までで、古い変更は戻せないこと', () async {
        // Arrange: 数量を2と3に交互に12回変える（変更前の下書きは10件だけ残る）
        final notifier = startOrder(
          const [],
          interpretations: [
            for (var i = 0; i < 12; i++)
              OrderInterpretation(proposal: OrderPatchProposal(quantity: i.isEven ? 2 : 3)),
            for (var i = 0; i < 11; i++) undo,
          ],
        );
        for (var i = 0; i < 12; i++) {
          await notifier.send('数量$i');
        }

        // Act
        for (var i = 0; i < 10; i++) {
          await notifier.send('取り消し$i');
        }

        // Assert: 3回目の変更の前（数量3）まで戻り、それ以上は戻せない
        expect(currentDraft().quantity, 3);
        await notifier.send('取り消し10');
        expect(lastMessage(), startsWith('取り消せる変更はありません。'));
        expect(currentDraft().quantity, 3);
      });

      test('やり直すと、積んだ下書きが空になること', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(proposal: productOnly),
            undo,
          ],
        );
        await notifier.send('カフェラテ');

        // Act
        notifier.reset();
        await notifier.send('取り消して');

        // Assert
        expect(lastMessage(), startsWith('取り消せる変更はありません。'));
      });

      test('注文が完了すると、積んだ下書きが空になること', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(proposal: productOnly),
            undo,
          ],
        );
        await notifier.send('カフェラテ');

        // Act
        (container.read(orderSettlementProvider.notifier) as _FakeOrderSettlementNotifier)
            .succeed();
        await pumpEventQueue();
        await notifier.send('取り消して');

        // Assert
        expect(lastMessage(), startsWith('取り消せる変更はありません。'));
      });

      test('別の利用者に替わると、積んだ下書きが空になること', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(proposal: productOnly),
            undo,
          ],
        );
        authEvents.add(_user('user-a'));
        await pumpEventQueue();
        await notifier.send('カフェラテ');

        // Act
        authEvents.add(_user('user-b'));
        await pumpEventQueue();
        await notifier.send('取り消して');

        // Assert
        expect(lastMessage(), startsWith('取り消せる変更はありません。'));
      });
    });

    group('意図ごとの応答', () {
      String lastMessage() => container.read(conversationalOrderProvider).messages.last.text;

      List<String> quickReplyLabels() {
        final replies = container.read(conversationalOrderProvider).quickReplies;
        return replies.map((r) => r.label).toList();
      }

      test('メニューの質問は、商品を選択肢にし、サイズなど次の質問は続けないこと', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(
              intent: OrderIntent.question,
              questionTopic: QuestionTopic.menu,
              categoryQuery: 'ラテ',
            ),
          ],
        );

        // Act
        await notifier.send('ラテってある？');

        // Assert
        expect(lastMessage(), '「ラテ」に当てはまる商品は1件あります。選ぶとご注文に進めます。');
        expect(quickReplyLabels(), ['カフェラテ', 'ほかの商品を選ぶ']);
        expect(currentDraft().product, isNull);
      });

      test('商品名だけ（カテゴリ無し）のメニューの質問も、部分一致の商品を選択肢にすること', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(
              proposal: OrderPatchProposal(productQuery: 'カフェ'),
              intent: OrderIntent.question,
              questionTopic: QuestionTopic.menu,
            ),
          ],
        );

        // Act
        await notifier.send('カフェ系統ある？');

        // Assert
        expect(lastMessage(), '「カフェ」に当てはまる商品は1件あります。選ぶとご注文に進めます。');
        expect(quickReplyLabels(), ['カフェラテ', 'ほかの商品を選ぶ']);
        expect(currentDraft().product, isNull);
      });

      test('質問で出た商品の選択肢をタップすると、発話解釈を通さず下書きに入ること', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(
              intent: OrderIntent.question,
              questionTopic: QuestionTopic.menu,
              categoryQuery: 'ラテ',
            ),
          ],
        );
        await notifier.send('ラテってある？');

        // Act
        await notifier.selectQuickReply(
          container.read(conversationalOrderProvider).quickReplies.first,
        );

        // Assert
        expect(gateway.calls, 1);
        expect(currentDraft().productId, 12);
      });

      test('店舗の質問は、照合した店舗を選択肢にし、見つからなければ一覧から選ぶ操作だけを出すこと', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(
              proposal: OrderPatchProposal(storeQuery: '新宿'),
              intent: OrderIntent.question,
              questionTopic: QuestionTopic.store,
            ),
            const OrderInterpretation(
              proposal: OrderPatchProposal(storeQuery: '池袋'),
              intent: OrderIntent.question,
              questionTopic: QuestionTopic.store,
            ),
          ],
        );

        // Act & Assert
        await notifier.send('新宿店ってある？');
        expect(quickReplyLabels(), ['東京新宿店', 'ほかの店舗を選ぶ']);
        expect(currentDraft().storeNumber, isNull);

        await notifier.send('池袋って店舗ある？');
        expect(lastMessage(), '「池袋」に当てはまる店舗は見つかりませんでした。');
        expect(quickReplyLabels(), ['ほかの店舗を選ぶ']);
        final replies = container.read(conversationalOrderProvider).quickReplies;
        expect(replies.single.opensStorePicker, isTrue);
      });

      test('価格の質問は決まった文面で答え、次の質問を続けること', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(
              intent: OrderIntent.question,
              questionTopic: QuestionTopic.price,
            ),
          ],
        );

        // Act
        await notifier.send('いくら？');

        // Assert
        expect(lastMessage(), startsWith('価格は注文確認画面で表示されます。'));
        expect(lastMessage(), contains('ご注文の商品を教えてください'));
      });

      test('項目だけの変更は、下書きを変えずにその項目の選択肢を出すこと', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          history: [lastOrder()],
          stores: [shinjuku, sendai],
          interpretations: [
            const OrderInterpretation(proposal: fullOrder),
            const OrderInterpretation(intent: OrderIntent.editField, targetField: EditTarget.store),
            const OrderInterpretation(
              intent: OrderIntent.editField,
              targetField: EditTarget.quantity,
            ),
          ],
        );
        await pumpEventQueue();
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        final before = currentDraft();

        // Act & Assert: 店舗
        await notifier.send('店舗変えたい');
        expect(lastMessage(), 'どの店舗に変更しますか？');
        expect(quickReplyLabels(), ['東京新宿店（前回の店舗）', 'ほかの店舗を選ぶ']);

        // Act & Assert: 数量
        await notifier.send('数量を変えたい');
        expect(lastMessage(), 'どの数量に変更しますか？');
        expect(quickReplyLabels(), ['1個', '2個', '3個', '4個']);

        expect(currentDraft(), same(before));
      });

      test('数量の選択肢をタップすると、数量が変わること', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(proposal: fullOrder),
            const OrderInterpretation(
              intent: OrderIntent.editField,
              targetField: EditTarget.quantity,
            ),
          ],
        );
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        await notifier.send('数量を変えたい');

        // Act
        await notifier.selectQuickReply(
          container.read(conversationalOrderProvider).quickReplies.last,
        );

        // Assert
        expect(currentDraft().quantity, 4);
      });

      group('サイズの指定', () {
        const unavailableSize = OrderPatchProposal(sizeName: 'Venti');
        final sizeLabels = cafeLatte.sizeList;

        test('選べないサイズは、案内のあとにサイズの選択肢（タップできるチップ）を出すこと', () async {
          // Arrange: 全項目が揃ったあとで、商品に無いサイズを言う
          final notifier = startOrder([fullOrder, unavailableSize]);
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

          // Act
          await notifier.send('ベンティで');

          // Assert: 案内は文章、選択肢はチップ。サイズは変わらない
          expect(lastMessage(), contains('カフェラテのサイズはShort・Tall・Grande・GGからお選びください。'));
          expect(quickReplyLabels(), sizeLabels);
          expect(currentDraft().sizeName, 'Grande');
        });

        test('選べないサイズのチップをタップすると、そのサイズが下書きに入ること', () async {
          // Arrange
          final notifier = startOrder([fullOrder, unavailableSize]);
          await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
          await notifier.send('ベンティで');

          // Act
          final shortReply = container.read(conversationalOrderProvider).quickReplies.first;
          await notifier.selectQuickReply(shortReply);

          // Assert
          expect(shortReply.proposal?.sizeName, 'Short');
          expect(currentDraft().sizeName, 'Short');
          expect(currentDraft().unitPrice, 400);
        });

        test('別の項目が未決定でも、案内に合わせてサイズの選択肢を出すこと', () async {
          // Arrange: 次に聞く項目は温度
          final notifier = startOrder([
            const OrderPatchProposal(productQuery: 'カフェラテ', sizeName: 'Venti'),
          ]);

          // Act
          await notifier.send('カフェラテのベンティ');

          // Assert
          expect(lastMessage(), contains('からお選びください。'));
          expect(lastMessage(), isNot(contains('どちらにしますか')));
          expect(quickReplyLabels(), sizeLabels);
        });

        test('サイズが未決定のときは、案内に続けて「サイズはどれにしますか？」とチップを出すこと', () async {
          // Arrange
          final notifier = startOrder([
            const OrderPatchProposal(
              productQuery: 'カフェラテ',
              temperature: TemperatureHint.ice,
              sizeName: 'Venti',
            ),
          ]);

          // Act
          await notifier.send('アイスのカフェラテのベンティ');

          // Assert
          expect(lastMessage(), contains('からお選びください。'));
          expect(lastMessage(), contains('サイズはどれにしますか？'));
          expect(quickReplyLabels(), sizeLabels);
        });

        test('最小・最大は、その商品の先頭・末尾のサイズに解決すること', () async {
          // Arrange
          final notifier = startOrder([
            productOnly,
            const OrderPatchProposal(sizeName: OrderDraftResolver.smallestSize),
            const OrderPatchProposal(sizeName: OrderDraftResolver.largestSize),
          ]);
          await notifier.send('カフェラテ');

          // Act & Assert
          await notifier.send('一番小さいので');
          expect(currentDraft().sizeName, 'Short');
          await notifier.send('一番大きいのにして');
          expect(currentDraft().sizeName, 'GG');
          expect(lastMessage(), isNot(contains(OrderDraftResolver.largestSize)));
        });

        test('商品が未確定のときの最小は、商品を選んだときに解決すること', () async {
          // Arrange
          final notifier = startOrder([
            const OrderPatchProposal(sizeName: OrderDraftResolver.smallestSize),
            productOnly,
          ]);

          // Act
          await notifier.send('一番小さいので');
          expect(lastMessage(), isNot(contains(OrderDraftResolver.smallestSize)));
          expect(currentDraft().sizeName, isNull);
          await notifier.send('カフェラテ');

          // Assert
          expect(currentDraft().sizeName, 'Short');
          expect(currentDraft().unitPrice, 400);
        });

        test('Small と言われても、Short と登録された商品の Short に解決すること', () async {
          // Arrange
          final notifier = startOrder([productOnly, const OrderPatchProposal(sizeName: 'Small')]);
          await notifier.send('カフェラテ');

          // Act
          await notifier.send('スモールで');

          // Assert
          expect(currentDraft().sizeName, 'Short');
        });
      });

      test('注文確認へ進みたいときは、ボタンの案内だけをして、カートへ反映しないこと', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(proposal: fullOrder),
            const OrderInterpretation(intent: OrderIntent.proceed),
          ],
        );
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

        // Act
        await notifier.send('これでお願い');

        // Assert: 反映は利用者がボタンを押したときだけ
        expect(lastMessage(), '下のボタンから注文確認へ進めます。');
        expect(quickReplyLabels(), isEmpty);
        verifyCartNeverApplied();
      });

      test('雑談は、検証を通ったモデルの返答のあとに注文の続きを聞き、下書きは変えないこと', () async {
        // Arrange
        final notifier = startOrder(
          const [],
          interpretations: [
            const OrderInterpretation(intent: OrderIntent.other, reply: 'こんにちは。ご注文はお決まりですか？'),
          ],
        );

        // Act
        await notifier.send('こんにちは');

        // Assert
        expect(lastMessage().split('\n').first, 'こんにちは。ご注文はお決まりですか？');
        expect(lastMessage(), contains('ご注文の商品を教えてください'));
        expect(currentDraft().product, isNull);
      });
    });

    group('序数での選択', () {
      ProductDetail latteDetail(int id, String name) {
        return ProductDetail(
          id: id,
          name: name,
          description: '',
          temperatureTypeList: const ['HOT', 'ICE'],
          temperatureTypeIds: const [1, 2],
          sizeList: const ['Short', 'Tall', 'Grande', 'GG'],
          sizeIds: const [1, 2, 3, 4],
          price: const [400, 450, 500, 550],
        );
      }

      // 「ラテ」に当てはまる商品が3つあるカタログ（曖昧な商品の聞き返しで、3件の選択肢が出る）
      const latteCatalog = OrderCatalog(
        products: [
          CatalogProduct(id: 12, name: 'カフェラテ'),
          CatalogProduct(id: 2, name: '抹茶ラテ'),
          CatalogProduct(id: 3, name: 'バニララテ'),
        ],
        stores: [
          CatalogStore(storeNumber: '0003', storeName: '東京新宿店'),
          CatalogStore(storeNumber: '0002', storeName: '仙台駅前店'),
        ],
      );
      const askLatte = OrderPatchProposal(productQuery: 'ラテ');
      const askStore = OrderPatchProposal(storeQuery: '店');
      const unreadable = OrderPatchProposal();

      setUp(() {
        when(() => service.loadCatalog()).thenAnswer((_) async => latteCatalog);
        when(() => service.loadProductDetail(2)).thenAnswer((_) async => latteDetail(2, '抹茶ラテ'));
        when(() => service.loadProductDetail(3)).thenAnswer((_) async => latteDetail(3, 'バニララテ'));
      });

      ConversationalOrderState currentState() => container.read(conversationalOrderProvider);

      List<String> quickReplyLabels() => [for (final r in currentState().quickReplies) r.label];

      List<String> userTexts() {
        return [
          for (final message in currentState().messages)
            if (message.role == ConversationRole.user) message.text,
        ];
      }

      // 「ラテで」と送って、3件の商品の選択肢（カフェラテ／抹茶ラテ／バニララテ）が出た状態にする
      Future<ConversationalOrderNotifier> startWithLatteChoices(
        List<OrderPatchProposal> script,
      ) async {
        final notifier = startOrder(script);
        await notifier.send('ラテで');
        expect(currentState().choices, ['カフェラテ', '抹茶ラテ', 'バニララテ']);
        return notifier;
      }

      // 履歴と店舗がある初期表示（前回と同じ・カフェラテ・ほかの商品を選ぶ・店舗から選ぶ）にする
      ConversationalOrderNotifier startWithEntryChoices(List<OrderPatchProposal> script) {
        return startOrder(script, history: [lastOrder()], stores: [shinjuku, sendai]);
      }

      group('商品の聞き返しの選択肢', () {
        test('「二つ目で」で、2番目の商品が発話解釈を通さずに下書きへ入ること', () async {
          // Arrange
          final notifier = await startWithLatteChoices([askLatte]);

          // Act
          final succeeded = await notifier.send('二つ目で');

          // Assert
          expect(succeeded, isTrue);
          expect(gateway.calls, 1);
          expect(currentDraft().productId, 2);
          expect(currentDraft().productName, '抹茶ラテ');
          expect(currentState().choices, isEmpty);
          // 選択肢をタップしたときと同じく、選んだ商品の文言が利用者の発言として残る
          expect(userTexts(), ['ラテで', '抹茶ラテ']);
          verifyCartNeverApplied();
        });

        const ordinals = <String, int>{
          '一番上の': 12,
          '最初の': 12,
          '2番目': 2,
          '三つ目をお願いします': 3,
          '最後の': 3,
          '一番下': 3,
        };
        for (final entry in ordinals.entries) {
          test('「${entry.key}」で、商品ID ${entry.value} が選ばれ、発話解釈を呼ばないこと', () async {
            // Arrange
            final notifier = await startWithLatteChoices([askLatte]);

            // Act
            await notifier.send(entry.key);

            // Assert
            expect(gateway.calls, 1);
            expect(currentDraft().productId, entry.value);
          });
        }

        test('序数で選んだ変更は、取り消しの履歴に積まれて1手戻せること', () async {
          // Arrange
          final notifier = startOrder(
            const [],
            interpretations: [
              const OrderInterpretation(proposal: askLatte),
              const OrderInterpretation(intent: OrderIntent.undo),
            ],
          );
          await notifier.send('ラテで');
          await notifier.send('二つ目で');
          expect(currentDraft().productId, 2);

          // Act
          await notifier.send('あ、間違えた');

          // Assert
          expect(currentDraft().productId, isNull);
          expect(currentState().messages.last.text, contains('商品：抹茶ラテ'));
          expect(gateway.calls, 2);
        });

        test('選択肢の件数を超える序数は、モデルへ進むこと', () async {
          // Arrange
          final notifier = await startWithLatteChoices([askLatte, unreadable]);

          // Act
          await notifier.send('五つ目');

          // Assert
          expect(gateway.calls, 2);
          expect(currentDraft().productId, isNull);
        });

        test('序数以外の内容が混じる発話は、モデルへ進むこと', () async {
          // Arrange
          final notifier = await startWithLatteChoices([askLatte, unreadable]);

          // Act
          await notifier.send('二つ目のサイズを大きく');

          // Assert
          expect(gateway.calls, 2);
          expect(currentDraft().productId, isNull);
        });

        test('序数でない発話は、モデルへ進むこと', () async {
          // Arrange
          final notifier = await startWithLatteChoices([askLatte, unreadable]);

          // Act
          await notifier.send('バニラ');

          // Assert
          expect(gateway.calls, 2);
        });
      });

      group('次の質問に答えるための選択肢', () {
        test('「一番上の」で、先頭の「前回と同じ」が適用されること', () async {
          // Arrange
          final notifier = startWithEntryChoices(const []);
          await pumpEventQueue();

          // Act
          await notifier.send('一番上の');

          // Assert
          expect(gateway.calls, 0);
          expect(currentDraft().productId, 12);
          expect(currentDraft().temperatureTypeId, 2);
          expect(currentDraft().sizeId, 3);
          // 利用者が入力した発話がそのまま残る
          expect(userTexts(), ['一番上の']);
        });

        test('「最後の」は、商品・店舗の一覧を開く操作を数えず、変更案を持つ最後の選択肢になること', () async {
          // Arrange: 前回と同じ → カフェラテ → ほかの商品を選ぶ → 店舗から選ぶ
          final notifier = startWithEntryChoices(const []);
          await pumpEventQueue();
          expect(quickReplyLabels().last, '店舗から選ぶ');

          // Act
          await notifier.send('最後の');

          // Assert: 商品だけが決まる（前回と同じ ではない。一覧を開く操作でもない）
          expect(gateway.calls, 0);
          expect(currentDraft().productId, 12);
          expect(currentDraft().temperatureTypeId, isNull);
          expect(userTexts(), ['最後の']);
        });

        test('店舗の聞き返しのチップを「最後の」で選ぶと、その店舗が下書きに入ること', () async {
          // Arrange: 「店」に当てはまる2店舗
          final notifier = startOrder(const [askStore], stores: [shinjuku, sendai]);
          await pumpEventQueue();
          await notifier.send('店で');
          expect(quickReplyLabels(), ['東京新宿店', '仙台駅前店']);

          // Act
          await notifier.send('最後の');

          // Assert
          expect(gateway.calls, 1);
          expect(currentDraft().storeNumber, '0002');
          expect(currentDraft().storeName, '仙台駅前店');
          expect(userTexts(), ['店で', '最後の']);
        });

        test('選択肢の件数を超える序数は、モデルへ進むこと', () async {
          // Arrange: 変更案を持つ選択肢は2件（前回と同じ・カフェラテ）
          final notifier = startWithEntryChoices(const [unreadable]);
          await pumpEventQueue();

          // Act
          await notifier.send('三つ目');

          // Assert
          expect(gateway.calls, 1);
          expect(currentDraft().productId, isNull);
        });
      });

      group('候補が無いとき', () {
        test('選択肢が無ければ、序数の発話でもモデルへ進むこと', () async {
          // Arrange
          final notifier = startOrder(const [unreadable]);

          // Act
          await notifier.send('二つ目で');

          // Assert
          expect(gateway.calls, 1);
          expect(currentDraft().productId, isNull);
        });

        test('商品・店舗の一覧を開く操作の選択肢だけのときは、序数を数えずモデルへ進むこと', () async {
          // Arrange
          final notifier = startOrder(const [unreadable], stores: [shinjuku, sendai]);
          await pumpEventQueue();
          expect(quickReplyLabels(), ['ほかの商品を選ぶ', '店舗から選ぶ']);

          // Act
          await notifier.send('一番上の');

          // Assert
          expect(gateway.calls, 1);
        });
      });
    });

    group('reset', () {
      test('やり直すと下書きが消え、カートへ反映できなくなること', () async {
        // Arrange
        final notifier = startOrder([fullOrder]);
        await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');
        expect(currentDraft().isReady, isTrue);

        // Act
        notifier.reset();
        final applied = await notifier.applyToCart(replaceExisting: false);

        // Assert
        expect(currentDraft().isReady, isFalse);
        expect(applied, isFalse);
        verifyCartNeverApplied();
      });
    });

    group('選択肢', () {
      List<String> quickReplyLabels() {
        final replies = container.read(conversationalOrderProvider).quickReplies;
        return replies.map((r) => r.label).toList();
      }

      test('履歴があれば、初期表示に「前回と同じ」の選択肢が出ること', () async {
        // Act
        startOrder(const [], history: [lastOrder()], stores: [shinjuku, sendai]);
        await pumpEventQueue();

        // Assert
        expect(quickReplyLabels(), ['前回と同じ：カフェラテ ICE Grande', 'カフェラテ', 'ほかの商品を選ぶ', '店舗から選ぶ']);
      });

      test('商品を聞かれたときも、よく注文する商品が選択肢に出て、タップで商品が決まること', () async {
        // Arrange
        final notifier = startOrder(
          [const OrderPatchProposal()],
          history: [lastOrder()],
          stores: [shinjuku, sendai],
        );
        await pumpEventQueue();

        // Act: 商品を読み取れない発話
        await notifier.send('こんにちは');

        // Assert
        expect(currentDraft().productId, isNull);
        expect(quickReplyLabels(), ['カフェラテ', 'ほかの商品を選ぶ']);

        // Act
        await notifier.selectQuickReply(
          container.read(conversationalOrderProvider).quickReplies.first,
        );

        // Assert: 商品だけが決まり、次の質問（温度）に進む
        expect(currentDraft().productId, 12);
        expect(gateway.calls, 1);
      });

      test('初期表示の選択肢は履歴から2つまでで、末尾に商品・店舗を一覧から選ぶ操作が付くこと', () async {
        // Arrange: カフェラテの注文に加えて、別の商品（ソイラテ）の注文が2回ある
        MobileOrderHistory soyLatteOrder(int day) {
          return MobileOrderHistory(
            orderId: 'order-soy-$day',
            usage: 2,
            createdAt: DateTime.utc(2026, 10, day),
            storeNumber: '0003',
            storeName: '東京新宿店',
            storeAddress: '',
            pickupNumber: '$day',
            priceWithoutTax: 500,
            priceWithTax: 540,
            paymentMethod: 'card',
            items: [
              MobileOrderHistoryItem(
                productId: 13,
                productName: 'ソイラテ',
                sizeId: 3,
                sizeName: 'Tall',
                temperatureTypeId: 1,
                temperatureTypeName: 'HOT',
                count: 1,
                subtotalWithoutTax: 500,
              ),
            ],
          );
        }

        // Act
        startOrder(
          const [],
          history: [lastOrder(), soyLatteOrder(2), soyLatteOrder(3)],
          stores: [shinjuku, sendai],
        );
        await pumpEventQueue();

        // Assert: 前回と同じ（新しい順に2つ）→ 一覧から選ぶ2つ。全体で4つ
        final replies = container.read(conversationalOrderProvider).quickReplies;
        expect(replies.map((r) => r.label), [
          '前回と同じ：ソイラテ HOT Tall',
          '前回と同じ：カフェラテ ICE Grande',
          'ほかの商品を選ぶ',
          '店舗から選ぶ',
        ]);
        expect(replies[2].opensProductPicker, isTrue);
        expect(replies[3].opensStorePicker, isTrue);
      });

      test('「前回と同じ」にできない履歴（複数商品の注文）からは、商品の選択肢が出ること', () async {
        // Arrange: カフェラテとソイラテを1回で注文した履歴
        final multiItemOrder = MobileOrderHistory(
          orderId: 'order-multi',
          usage: 2,
          createdAt: DateTime.utc(2026, 10),
          storeNumber: '0003',
          storeName: '東京新宿店',
          storeAddress: '',
          pickupNumber: '1',
          priceWithoutTax: 1000,
          priceWithTax: 1080,
          paymentMethod: 'card',
          items: [
            historyItem(),
            MobileOrderHistoryItem(
              productId: 13,
              productName: 'ソイラテ',
              sizeId: 3,
              sizeName: 'Tall',
              temperatureTypeId: 1,
              temperatureTypeName: 'HOT',
              count: 1,
              subtotalWithoutTax: 500,
            ),
          ],
        );

        // Act
        startOrder(const [], history: [multiItemOrder], stores: [shinjuku, sendai]);
        await pumpEventQueue();

        // Assert
        expect(quickReplyLabels(), ['カフェラテ', 'ソイラテ', 'ほかの商品を選ぶ', '店舗から選ぶ']);
      });

      test('履歴が無くても、商品・店舗を一覧から選ぶ操作が初期表示に出ること', () async {
        // Act
        startOrder(const [], stores: [shinjuku, sendai]);
        await pumpEventQueue();

        // Assert
        expect(quickReplyLabels(), ['ほかの商品を選ぶ', '店舗から選ぶ']);
      });

      test('商品の一覧から選んだ商品が、発話解釈を呼ばずに下書きへ入ること', () async {
        // Arrange
        final notifier = startOrder(const [], history: [lastOrder()], stores: [shinjuku, sendai]);
        await pumpEventQueue();

        // Act
        final products = await notifier.pickableProducts();
        await notifier.selectProduct('カフェラテ');

        // Assert
        expect(products, ['カフェラテ']);
        expect(gateway.calls, 0);
        expect(currentDraft().productId, 12);
      });

      test('商品一覧の取得に失敗した場合は null を返し、会話は続けられること', () async {
        // Arrange
        final notifier = startOrder([fullOrder]);
        when(
          () => service.loadCatalog(),
        ).thenAnswer((_) async => throw Exception('catalog failed'));

        // Act
        final products = await notifier.pickableProducts();

        // Assert
        expect(products, isNull);
        expect(currentDraft().isReady, isFalse);
      });

      group('現在地からの距離', () {
        // 東京駅にいる。新宿店（約6.9km）より、東京駅の近くの店舗（約0.15km）の方が近い
        final tokyoStation = Position(
          latitude: 35.681236,
          longitude: 139.767125,
          timestamp: DateTime.utc(2026, 10),
          accuracy: 10,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: 0,
          speedAccuracy: 0,
        );
        final farStore = StoreMobileOrder(
          storeNumber: '0003',
          storeName: '東京新宿店',
          address: '東京都新宿区新宿3-1-1',
          latitude: 35.689487,
          longitude: 139.691711,
        );
        final nearStore = StoreMobileOrder(
          storeNumber: '0043',
          storeName: '東京駅八重洲口南店',
          address: '東京都中央区八重洲2-1-1',
          latitude: 35.680300,
          longitude: 139.768500,
        );
        final noLocationStore = StoreMobileOrder(storeNumber: '0002', storeName: '仙台駅前店');

        test('店舗の一覧は、現在地が分かれば近い順に並び、距離が付くこと', () async {
          // Arrange
          final notifier = startOrder(
            const [],
            stores: [farStore, noLocationStore, nearStore],
            position: tokyoStation,
          );
          await pumpEventQueue();

          // Act
          final stores = notifier.pickableStores();

          // Assert: 座標が不明な店舗は最後
          expect(stores.map((s) => s.storeNumber), ['0043', '0003', '0002']);
          expect(stores.first.distance, closeTo(0.15, 0.05));
          expect(stores[1].distance, closeTo(6.9, 0.2));
        });

        test('現在地が分からなければ、一覧は元の順序のままで距離は付かないこと', () async {
          // Arrange
          final notifier = startOrder(const [], stores: [farStore, nearStore]);
          await pumpEventQueue();

          // Act
          final stores = notifier.pickableStores();

          // Assert
          expect(stores.map((s) => s.storeNumber), ['0003', '0043']);
          expect(stores.every((s) => (s.distance ?? 0) == 0), isTrue);
        });

        test('店舗の質問に答える選択肢に、現在地からの距離が付くこと', () async {
          // Arrange
          final notifier = startOrder(
            const [],
            stores: [farStore, nearStore],
            position: tokyoStation,
            interpretations: [
              const OrderInterpretation(
                proposal: OrderPatchProposal(storeQuery: '新宿'),
                intent: OrderIntent.question,
                questionTopic: QuestionTopic.store,
              ),
            ],
          );
          await pumpEventQueue();

          // Act
          await notifier.send('新宿店ってある？');

          // Assert
          expect(quickReplyLabels(), ['東京新宿店（約6.9km）', 'ほかの店舗を選ぶ']);
        });

        test('店舗の選択肢に、近い店舗が距離つきで出ること', () async {
          // Arrange: 店舗以外が揃った状態で店舗を聞かれる。履歴・選択中の店舗が無いので近い順だけで並ぶ
          const withoutStore = OrderPatchProposal(
            productQuery: 'カフェラテ',
            temperature: TemperatureHint.ice,
            sizeName: 'Grande',
            quantity: 2,
            usage: OrderType.toGo,
          );
          final notifier = startOrder(
            [withoutStore],
            stores: [farStore, nearStore],
            position: tokyoStation,
          );
          await pumpEventQueue();

          // Act
          await notifier.send('アイスのカフェラテをグランデで2つ、持ち帰りで');

          // Assert: 近い順に距離つきで並び、末尾に一覧から選ぶ操作が付く
          final replies = container.read(conversationalOrderProvider).quickReplies;
          expect(
            [for (final reply in replies) reply.label],
            ['東京駅八重洲口南店（近い店舗・約160m）', '東京新宿店（近い店舗・約6.9km）', 'ほかの店舗を選ぶ'],
          );
        });

        group('曖昧な店舗名の聞き返し', () {
          // 「駅前」に当てはまる8店舗。カタログの順（1号店 → 8号店）と、東京駅からの近さの順（8号店 → 1号店）は逆。
          // 緯度を0.01度（約1.1km）ずつずらすので、8号店は約1.1km、1号店は約8.9km になる。
          final eightStores = [
            for (var number = 1; number <= 8; number++)
              StoreMobileOrder(
                storeNumber: '01${number.toString().padLeft(2, '0')}',
                storeName: '駅前$number号店',
                latitude: 35.681236 + (9 - number) * 0.01,
                longitude: 139.767125,
              ),
          ];
          // 「駅前」は場所の目安を表す一般語で近い順の提案になるため、
          // 店名の一致での聞き返しは、店名の一部になる語で確かめる
          const askedStore = OrderPatchProposal(storeQuery: '号店');
          const askedMessage = '「号店」に当てはまる店舗が複数あります。どちらの店舗ですか？';

          // 指定した店舗をカタログにも載せる
          void stubCatalog(
            List<StoreMobileOrder> stores, {
            List<CatalogProduct> products = const [CatalogProduct(id: 12, name: 'カフェラテ')],
          }) {
            when(() => service.loadCatalog()).thenAnswer(
              (_) async => OrderCatalog(
                products: products,
                stores: [
                  for (final store in stores)
                    CatalogStore(storeNumber: store.storeNumber, storeName: store.storeName),
                ],
              ),
            );
          }

          ConversationalOrderState currentState() => container.read(conversationalOrderProvider);

          test('現在地が分かれば、近い順の上位5件が距離つきで出て、末尾に店舗の一覧から選ぶ操作が付くこと', () async {
            // Arrange
            stubCatalog(eightStores);
            final notifier = startOrder(
              const [askedStore],
              stores: eightStores,
              position: tokyoStation,
            );
            await pumpEventQueue();

            // Act
            await notifier.send('駅前で');

            // Assert
            expect(currentState().messages.last.text, askedMessage);
            expect(currentState().choices, isEmpty);
            expect(quickReplyLabels(), [
              '駅前8号店（約1.1km）',
              '駅前7号店（約2.2km）',
              '駅前6号店（約3.3km）',
              '駅前5号店（約4.4km）',
              '駅前4号店（約5.6km）',
              'ほかの店舗を選ぶ',
            ]);
            final replies = currentState().quickReplies;
            expect(replies.last.opensStorePicker, isTrue);
            expect(replies.first.message, '駅前8号店');
            expect(replies.first.proposal?.storeQuery, '駅前8号店');
            expect(currentDraft().storeNumber, isNull);
          });

          test('現在地が分からなければ、一致した順のまま5件が距離なしで出て、末尾に店舗の一覧から選ぶ操作が付くこと', () async {
            // Arrange
            stubCatalog(eightStores);
            final notifier = startOrder(const [askedStore], stores: eightStores);
            await pumpEventQueue();

            // Act
            await notifier.send('駅前で');

            // Assert
            expect(currentState().messages.last.text, askedMessage);
            expect(quickReplyLabels(), ['駅前1号店', '駅前2号店', '駅前3号店', '駅前4号店', '駅前5号店', 'ほかの店舗を選ぶ']);
            expect(currentState().quickReplies.last.opensStorePicker, isTrue);
          });

          test('一致がちょうど5件のときは、5件だけ出て店舗の一覧から選ぶ操作は付かないこと', () async {
            // Arrange
            final fiveStores = eightStores.take(5).toList();
            stubCatalog(fiveStores);
            final notifier = startOrder(const [askedStore], stores: fiveStores);
            await pumpEventQueue();

            // Act
            await notifier.send('駅前で');

            // Assert
            expect(quickReplyLabels(), ['駅前1号店', '駅前2号店', '駅前3号店', '駅前4号店', '駅前5号店']);
            expect(currentState().quickReplies.any((r) => r.opensStorePicker), isFalse);
          });

          test('一致が2件のときは、2件だけが近い順に出て、店舗の一覧から選ぶ操作は付かないこと', () async {
            // Arrange
            final twoStores = eightStores.take(2).toList();
            stubCatalog(twoStores);
            final notifier = startOrder(
              const [askedStore],
              stores: twoStores,
              position: tokyoStation,
            );
            await pumpEventQueue();

            // Act
            await notifier.send('駅前で');

            // Assert: 2号店の方が東京駅に近い
            expect(currentState().messages.last.text, askedMessage);
            expect(quickReplyLabels(), ['駅前2号店（約7.8km）', '駅前1号店（約8.9km）']);
            expect(currentState().quickReplies.any((r) => r.opensStorePicker), isFalse);
          });

          test('商品名が曖昧なときは、従来どおり文字列の選択肢で聞き返し、チップは出ないこと', () async {
            // Arrange
            stubCatalog(
              eightStores,
              products: const [
                CatalogProduct(id: 12, name: 'カフェラテ'),
                CatalogProduct(id: 2, name: '抹茶ラテ'),
              ],
            );
            final notifier = startOrder(
              const [OrderPatchProposal(productQuery: 'ラテ')],
              stores: eightStores,
              position: tokyoStation,
            );
            await pumpEventQueue();

            // Act
            await notifier.send('ラテで');

            // Assert
            expect(currentState().messages.last.text, '「ラテ」に当てはまる商品が複数あります。どれにしますか？');
            expect(currentState().choices, ['カフェラテ', '抹茶ラテ']);
            expect(currentState().quickReplies, isEmpty);
          });

          test('商品名と店舗名がどちらも曖昧なときは、商品の聞き返しを先に出し、店舗のチップは出さないこと', () async {
            // Arrange
            stubCatalog(
              eightStores,
              products: const [
                CatalogProduct(id: 12, name: 'カフェラテ'),
                CatalogProduct(id: 2, name: '抹茶ラテ'),
              ],
            );
            final notifier = startOrder(
              const [OrderPatchProposal(productQuery: 'ラテ', storeQuery: '駅前')],
              stores: eightStores,
              position: tokyoStation,
            );
            await pumpEventQueue();

            // Act
            await notifier.send('駅前でラテ');

            // Assert
            expect(currentState().choices, ['カフェラテ', '抹茶ラテ']);
            expect(currentState().quickReplies, isEmpty);
          });

          test('店舗のチップをタップすると、発話解釈を通さずにその店舗が下書きに入ること', () async {
            // Arrange
            stubCatalog(eightStores);
            final notifier = startOrder(
              const [askedStore],
              stores: eightStores,
              position: tokyoStation,
            );
            await pumpEventQueue();
            await notifier.send('駅前で');

            // Act: いちばん近い店舗のチップ
            await notifier.selectQuickReply(currentState().quickReplies.first);

            // Assert
            expect(gateway.calls, 1);
            expect(currentDraft().storeNumber, '0108');
            expect(currentDraft().storeName, '駅前8号店');
            final userTexts = [
              for (final message in currentState().messages)
                if (message.role == ConversationRole.user) message.text,
            ];
            expect(userTexts, ['駅前で', '駅前8号店']);
          });

          group('場所の目安を表す一般語', () {
            const nearestMessage = '現在地から近い店舗です。どちらの店舗ですか？';
            const askedStoreGeneric = OrderPatchProposal(storeQuery: '駅前');

            // 東京駅から真北に [latitudeOffset] 度ずれた位置の店舗（0.01度で約1.1km）
            StoreMobileOrder storeAt(String number, String name, double latitudeOffset) {
              return StoreMobileOrder(
                storeNumber: number,
                storeName: name,
                latitude: 35.681236 + latitudeOffset,
                longitude: 139.767125,
              );
            }

            // 名前に「駅前」を含む店舗は遠く、近い店舗には「駅前」が付かない
            //（カタログの順は 遠い → 近い）
            final mixedStores = [
              storeAt('0300', '仙台駅前店', 2.7),
              storeAt('0200', '東京駅店', 0.02),
              storeAt('0100', '新宿店', 0.01),
            ];

            // 「丸の内N号店」7店舗（カタログの順は 7号店 → 1号店。N号店は約1.1km × N）
            final sevenStores = [
              for (var number = 7; number >= 1; number--)
                storeAt('02${number.toString().padLeft(2, '0')}', '丸の内$number号店', number * 0.01),
            ];

            test('名前に「駅前」を含まなくても、現在地から近い順に出て、聞き返しの文面が変わること', () async {
              // Arrange: 名前の一致なら遠い「仙台駅前店」だけになり、そのまま選ばれてしまう
              stubCatalog(mixedStores);
              final notifier = startOrder(
                const [OrderPatchProposal(storeQuery: '駅前')],
                stores: mixedStores,
                position: tokyoStation,
              );
              await pumpEventQueue();

              // Act
              await notifier.send('駅前で');

              // Assert
              expect(currentState().messages.last.text, nearestMessage);
              expect(currentState().choices, isEmpty);
              expect(quickReplyLabels(), ['新宿店（約1.1km）', '東京駅店（約2.2km）', '仙台駅前店（約300.2km）']);
              expect(currentState().quickReplies.any((r) => r.opensStorePicker), isFalse);
              expect(currentDraft().storeNumber, isNull);
            });

            test('近い順の店舗のチップをタップすると、発話解釈を通さずにその店舗が下書きに入ること', () async {
              // Arrange
              stubCatalog(mixedStores);
              final notifier = startOrder(
                const [OrderPatchProposal(storeQuery: '駅前')],
                stores: mixedStores,
                position: tokyoStation,
              );
              await pumpEventQueue();
              await notifier.send('駅前で');

              // Act
              await notifier.selectQuickReply(currentState().quickReplies.first);

              // Assert
              expect(gateway.calls, 1);
              expect(currentDraft().storeNumber, '0100');
              expect(currentDraft().storeName, '新宿店');
            });

            test('全店舗から近い順の上位5件が出て、5件を超えるときは店舗の一覧から選ぶ操作が付くこと', () async {
              // Arrange
              stubCatalog(sevenStores);
              final notifier = startOrder(
                const [OrderPatchProposal(storeQuery: '駅前')],
                stores: sevenStores,
                position: tokyoStation,
              );
              await pumpEventQueue();

              // Act
              await notifier.send('駅前で');

              // Assert
              expect(currentState().messages.last.text, nearestMessage);
              expect(quickReplyLabels(), [
                '丸の内1号店（約1.1km）',
                '丸の内2号店（約2.2km）',
                '丸の内3号店（約3.3km）',
                '丸の内4号店（約4.4km）',
                '丸の内5号店（約5.6km）',
                'ほかの店舗を選ぶ',
              ]);
              expect(currentState().quickReplies.last.opensStorePicker, isTrue);
            });

            test('今注文できない店舗は出ず、残りが5件ちょうどなら店舗の一覧から選ぶ操作は付かないこと', () async {
              // Arrange: 6店舗のうち、いちばん近い1号店だけ注文できない
              when(() => service.canOrderAt(any())).thenAnswer((invocation) {
                final store = invocation.positionalArguments.first as StoreMobileOrder;
                return store.storeNumber != '0201';
              });
              final sixStores = sevenStores.where((s) => s.storeNumber != '0207').toList();
              stubCatalog(sixStores);
              final notifier = startOrder(
                const [OrderPatchProposal(storeQuery: '駅前')],
                stores: sixStores,
                position: tokyoStation,
              );
              await pumpEventQueue();

              // Act
              await notifier.send('駅前で');

              // Assert
              expect(quickReplyLabels(), [
                '丸の内2号店（約2.2km）',
                '丸の内3号店（約3.3km）',
                '丸の内4号店（約4.4km）',
                '丸の内5号店（約5.6km）',
                '丸の内6号店（約6.7km）',
              ]);
            });

            for (final query in ['近くの店', '最寄り', '駅', '近く', '駅前のお店']) {
              test('店名に含まれない語「$query」でも、現在地から近い順に出ること', () async {
                // Arrange
                stubCatalog(mixedStores);
                final notifier = startOrder(
                  [OrderPatchProposal(storeQuery: query)],
                  stores: mixedStores,
                  position: tokyoStation,
                );
                await pumpEventQueue();

                // Act
                await notifier.send('$queryで');

                // Assert
                expect(currentState().messages.last.text, nearestMessage);
                expect(quickReplyLabels(), ['新宿店（約1.1km）', '東京駅店（約2.2km）', '仙台駅前店（約300.2km）']);
              });
            }

            test('現在地が分からないときは従来どおり名前の一致で聞き返すこと', () async {
              // Arrange: 「駅前」を名前に含む店舗が複数ある
              final stores = [
                storeAt('0300', '仙台駅前店', 2.7),
                storeAt('0301', '大阪駅前店', 2.5),
                storeAt('0100', '新宿店', 0.01),
              ];
              stubCatalog(stores);
              final notifier = startOrder(const [askedStoreGeneric], stores: stores);
              await pumpEventQueue();

              // Act
              await notifier.send('駅前で');

              // Assert
              expect(currentState().messages.last.text, '「駅前」に当てはまる店舗が複数あります。どちらの店舗ですか？');
              expect(quickReplyLabels(), ['仙台駅前店', '大阪駅前店']);
            });

            test('現在地が分からず名前にも含まれない語のときは、見つからない旨を伝えること', () async {
              // Arrange
              stubCatalog(mixedStores);
              final notifier = startOrder(const [
                OrderPatchProposal(storeQuery: '近く'),
              ], stores: mixedStores);
              await pumpEventQueue();

              // Act
              await notifier.send('近くで');

              // Assert
              expect(currentState().messages.last.text, contains('「近く」に当てはまる店舗が見つかりませんでした。'));
              expect(quickReplyLabels(), isNot(contains('新宿店（約1.1km）')));
              expect(currentDraft().storeNumber, isNull);
            });

            test('現在地が分かっても店舗の座標が全店舗で分からないときは、従来どおり名前の一致で聞き返すこと', () async {
              // Arrange
              final stores = [
                StoreMobileOrder(storeNumber: '0002', storeName: '仙台駅前店'),
                StoreMobileOrder(storeNumber: '0010', storeName: '大阪駅前店'),
                StoreMobileOrder(storeNumber: '0003', storeName: '東京新宿店'),
              ];
              stubCatalog(stores);
              final notifier = startOrder(
                const [askedStoreGeneric],
                stores: stores,
                position: tokyoStation,
              );
              await pumpEventQueue();

              // Act
              await notifier.send('駅前で');

              // Assert
              expect(currentState().messages.last.text, '「駅前」に当てはまる店舗が複数あります。どちらの店舗ですか？');
              expect(quickReplyLabels(), ['仙台駅前店', '大阪駅前店']);
            });

            test('店名の一部になりうる語（新宿）は一般語として扱わず、名前の一致で絞ること', () async {
              // Arrange: 「新宿」に当てはまるのは遠い2店舗だけ。近い「東京駅店」は名前に含まれない
              final stores = [
                storeAt('0301', '新宿東口店', 0.05),
                storeAt('0302', '新宿西口店', 0.03),
                storeAt('0200', '東京駅店', 0.02),
              ];
              stubCatalog(stores);
              final notifier = startOrder(
                const [OrderPatchProposal(storeQuery: '新宿')],
                stores: stores,
                position: tokyoStation,
              );
              await pumpEventQueue();

              // Act
              await notifier.send('新宿で');

              // Assert: 一致した店舗だけが、近い順に出る
              expect(currentState().messages.last.text, '「新宿」に当てはまる店舗が複数あります。どちらの店舗ですか？');
              expect(quickReplyLabels(), ['新宿西口店（約3.3km）', '新宿東口店（約5.6km）']);
            });

            test('商品名が曖昧なときは商品の聞き返しを先に出し、近い順の店舗のチップは出さないこと', () async {
              // Arrange
              stubCatalog(
                mixedStores,
                products: const [
                  CatalogProduct(id: 12, name: 'カフェラテ'),
                  CatalogProduct(id: 2, name: '抹茶ラテ'),
                ],
              );
              final notifier = startOrder(
                const [OrderPatchProposal(productQuery: 'ラテ', storeQuery: '駅前')],
                stores: mixedStores,
                position: tokyoStation,
              );
              await pumpEventQueue();

              // Act
              await notifier.send('駅前でラテ');

              // Assert
              expect(currentState().choices, ['カフェラテ', '抹茶ラテ']);
              expect(currentState().quickReplies, isEmpty);
            });
          });
        });
      });

      test('履歴の取得に失敗しても、選択肢が出ないだけで自由入力は続けられること', () async {
        // Arrange
        final notifier = startOrder([fullOrder], historyFails: true);
        await pumpEventQueue();
        expect(quickReplyLabels(), isEmpty);

        // Act
        final succeeded = await notifier.send('新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで');

        // Assert
        expect(succeeded, isTrue);
        expect(currentDraft().isReady, isTrue);
      });

      test('選択肢のタップは発話解釈を呼ばず、カタログ照合済みの値で下書きへ反映されること', () async {
        // Arrange
        final notifier = startOrder(const [], history: [lastOrder()], stores: [shinjuku, sendai]);
        await pumpEventQueue();

        // Act
        final succeeded = await notifier.selectQuickReply(
          container.read(conversationalOrderProvider).quickReplies.first,
        );

        // Assert
        expect(succeeded, isTrue);
        expect(gateway.calls, 0);
        final draft = currentDraft();
        expect(draft.productId, 12);
        expect(draft.temperatureTypeId, 2);
        expect(draft.sizeId, 3);
        expect(draft.storeNumber, isNull);
        verifyCartNeverApplied();
      });

      test('店舗の選択肢は選択中、前回の店舗の順で出て、末尾に一覧から選ぶ操作が付くこと', () async {
        // Arrange
        final notifier = startOrder(const [], history: [lastOrder()], stores: [shinjuku, sendai]);
        await pumpEventQueue();
        container.read(selectedStoreProvider.notifier).store = sendai;

        // Act
        await notifier.selectQuickReply(
          container.read(conversationalOrderProvider).quickReplies.first,
        );

        // Assert
        expect(quickReplyLabels(), ['仙台駅前店（選択中）', '東京新宿店（前回の店舗）', 'ほかの店舗を選ぶ']);
        final replies = container.read(conversationalOrderProvider).quickReplies;
        expect(replies.last.opensStorePicker, isTrue);
      });

      test('店舗を選ぶと、前回の利用方法を先頭にして利用方法を聞き、選ぶと下書きが完成すること', () async {
        // Arrange
        final notifier = startOrder(const [], history: [lastOrder()], stores: [shinjuku, sendai]);
        await pumpEventQueue();
        await notifier.selectQuickReply(
          container.read(conversationalOrderProvider).quickReplies.first,
        );
        final storeReply = container
            .read(conversationalOrderProvider)
            .quickReplies
            .firstWhere((r) => r.label == '東京新宿店（前回の店舗）');

        // Act
        await notifier.selectQuickReply(storeReply);

        // Assert: 前回はお持ち帰りだったので、先頭に出す
        expect(currentDraft().storeNumber, '0003');
        expect(quickReplyLabels(), ['お持ち帰り', '店内']);

        // Act
        await notifier.selectQuickReply(
          container.read(conversationalOrderProvider).quickReplies.first,
        );

        // Assert
        expect(currentDraft().isReady, isTrue);
        expect(quickReplyLabels(), isEmpty);
        expect(gateway.calls, 0);
        verifyCartNeverApplied();
      });

      test('一覧から選んだ店舗が下書きに入り、注文できない店舗は一覧に出ないこと', () async {
        // Arrange
        when(() => service.canOrderAt(any())).thenAnswer((invocation) {
          final store = invocation.positionalArguments.first as StoreMobileOrder;
          return store.storeNumber != '0002';
        });
        final notifier = startOrder(const [], history: [lastOrder()], stores: [shinjuku, sendai]);
        await pumpEventQueue();

        // Act & Assert
        expect(notifier.pickableStores().map((s) => s.storeNumber), ['0003']);
        await notifier.selectQuickReply(
          container.read(conversationalOrderProvider).quickReplies.first,
        );
        await notifier.selectStore(shinjuku);
        expect(currentDraft().storeNumber, '0003');
      });

      test('やり直すと、初期表示の「前回と同じ」の選択肢に戻ること', () async {
        // Arrange
        final notifier = startOrder(const [], history: [lastOrder()], stores: [shinjuku, sendai]);
        await pumpEventQueue();
        await notifier.selectQuickReply(
          container.read(conversationalOrderProvider).quickReplies.first,
        );

        // Act
        notifier.reset();

        // Assert
        expect(quickReplyLabels(), ['前回と同じ：カフェラテ ICE Grande', 'カフェラテ', 'ほかの商品を選ぶ', '店舗から選ぶ']);
        expect(currentDraft().productId, isNull);
      });
    });
  });
}
