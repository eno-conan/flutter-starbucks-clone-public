import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/order_type.dart';
import 'package:testingapp/core/models/conversational_order.dart';
import 'package:testingapp/core/models/product_detail.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/order_draft_resolver.dart';

void main() {
  // カフェラテ: HOT/ICE、全サイズ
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
  // 抹茶ラテ: Tall のみ（size_id=2）。index+1 では Short と誤登録される商品
  final matchaLatte = ProductDetail(
    id: 2,
    name: '抹茶ラテ',
    description: '',
    temperatureTypeList: const ['HOT', 'ICE'],
    temperatureTypeIds: const [1, 2],
    sizeList: const ['Tall'],
    sizeIds: const [2],
    price: const [350],
  );
  // エスプレッソ: HOT のみ
  final espresso = ProductDetail(
    id: 3,
    name: 'エスプレッソ',
    description: '',
    temperatureTypeList: const ['HOT'],
    temperatureTypeIds: const [1],
    sizeList: const ['Short', 'Tall'],
    sizeIds: const [1, 2],
    price: const [300, 350],
  );
  final details = {
    for (final p in [cafeLatte, matchaLatte, espresso]) p.id: p,
  };

  const catalog = OrderCatalog(
    products: [
      CatalogProduct(id: 12, name: 'カフェラテ'),
      CatalogProduct(id: 2, name: '抹茶ラテ'),
      CatalogProduct(id: 3, name: 'エスプレッソ'),
    ],
    stores: [
      CatalogStore(storeNumber: '0003', storeName: '東京新宿店'),
      CatalogStore(storeNumber: '0002', storeName: '仙台駅前店'),
      CatalogStore(storeNumber: '0010', storeName: '大阪駅前店'),
    ],
  );

  final resolver = OrderDraftResolver(loadProductDetail: (id) async => details[id]);

  Future<DraftUpdateResult> apply(OrderPatchProposal proposal, [OrderDraft? draft]) {
    return resolver.apply(draft: draft ?? const OrderDraft(), proposal: proposal, catalog: catalog);
  }

  group('OrderDraftResolver', () {
    test('全項目が揃うとカタログのID・価格で下書きが完成すること', () async {
      final result = await apply(
        const OrderPatchProposal(
          productQuery: 'カフェラテ',
          temperature: TemperatureHint.ice,
          sizeName: 'Grande',
          quantity: 2,
          storeQuery: '新宿',
          usage: OrderType.toGo,
        ),
      );

      final draft = result.draft;
      expect(draft.isReady, isTrue);
      expect(draft.productId, 12);
      expect(draft.temperatureTypeId, 2);
      expect(draft.sizeId, 3);
      expect(draft.unitPrice, 500);
      expect(draft.subtotalWithoutTax, 1000);
      expect(draft.storeNumber, '0003');
      expect(draft.usage, OrderType.toGo);
    });

    test('選択肢の並び順ではなく size_id で解決すること（Tall のみの商品）', () async {
      final result = await apply(const OrderPatchProposal(productQuery: '抹茶ラテ'));

      // サイズが1種類なら自動で選択し、size_id はカタログ値（2）になる
      expect(result.draft.sizeId, 2);
      expect(result.draft.sizeName, 'Tall');
      expect(result.draft.unitPrice, 350);
    });

    test('曖昧な商品は適用せず候補を提示すること', () async {
      final result = await apply(const OrderPatchProposal(productQuery: 'ラテ'));

      expect(result.draft.product, isNull);
      expect(result.choices, ['カフェラテ', '抹茶ラテ']);
    });

    test('商品確定前の温度・サイズ指定を商品確定時に適用すること', () async {
      final first = await apply(
        const OrderPatchProposal(
          productQuery: 'ラテ',
          temperature: TemperatureHint.ice,
          sizeName: 'Tall',
        ),
      );
      final second = await apply(const OrderPatchProposal(productQuery: 'カフェラテ'), first.draft);

      expect(second.draft.temperatureTypeId, 2);
      expect(second.draft.sizeId, 2);
      expect(second.draft.temperatureHint, isNull);
      expect(second.draft.sizeHint, isNull);
    });

    test('商品確定前の温度・サイズ指定は、受付済みとして返信で伝え、商品が決まれば伝えないこと', () async {
      // 「トールホット2つ」: 商品が決まる前に、温度・サイズ・数量を一度に受ける
      final first = await apply(
        const OrderPatchProposal(temperature: TemperatureHint.hot, sizeName: 'Tall', quantity: 2),
      );

      expect(first.draft.pendingTemperature, TemperatureHint.hot);
      expect(first.draft.pendingSize, 'Tall');
      expect(first.reply.split('\n').first, '内容を更新しました（数量：1 → 2）');
      expect(first.reply, contains('ホット・Tallは商品が決まったら反映します。'));

      final second = await apply(const OrderPatchProposal(productQuery: 'カフェラテ'), first.draft);

      expect(second.draft.pendingTemperature, isNull);
      expect(second.draft.pendingSize, isNull);
      expect(second.draft.temperatureName, 'ホット');
      expect(second.reply, isNot(contains('商品が決まったら反映します')));
    });

    test('受付済みの指定が変わらないターンでは、案内を繰り返さないこと', () async {
      final first = await apply(const OrderPatchProposal(temperature: TemperatureHint.ice));
      final second = await apply(const OrderPatchProposal(quantity: 2), first.draft);

      expect(first.reply, contains('アイスは商品が決まったら反映します。'));
      expect(second.reply, isNot(contains('商品が決まったら反映します')));
    });

    test('受付済みの指定を言い直したときは、新しい指定を伝えること', () async {
      final first = await apply(const OrderPatchProposal(temperature: TemperatureHint.ice));
      final second = await apply(
        const OrderPatchProposal(temperature: TemperatureHint.hot),
        first.draft,
      );

      expect(second.draft.pendingTemperature, TemperatureHint.hot);
      expect(second.reply, contains('ホットは商品が決まったら反映します。'));
    });

    test('describePending は温度、サイズの順に並べ、相対的なサイズは言い換えること', () {
      const draft = OrderDraft(
        temperatureHint: TemperatureHint.hot,
        sizeHint: OrderDraftResolver.smallestSize,
      );

      expect(OrderDraftResolver.describePending(draft), ['ホット', '一番小さいサイズ']);
      expect(OrderDraftResolver.pendingSizeLabel(OrderDraftResolver.largestSize), '一番大きいサイズ');
      expect(OrderDraftResolver.pendingSizeLabel('Tall'), 'Tall');
      expect(OrderDraftResolver.pendingSizeLabel(null), isNull);
      expect(OrderDraftResolver.describePending(const OrderDraft()), isEmpty);
    });

    test('商品が用意していない温度は適用せず理由を返すこと', () async {
      final result = await apply(
        const OrderPatchProposal(productQuery: 'エスプレッソ', temperature: TemperatureHint.ice),
      );

      // ICE 指定は反映せず、ホットでよいかを改めて確認する（黙って HOT に変えない）
      expect(result.draft.temperatureName, isNull);
      expect(result.reply, contains('エスプレッソはホットのみご用意しています'));
      expect(result.choices, ['ホット']);
    });

    test('商品を変えると温度・サイズを選び直しにすること', () async {
      final first = await apply(
        const OrderPatchProposal(
          productQuery: 'カフェラテ',
          temperature: TemperatureHint.ice,
          sizeName: 'GG',
        ),
      );
      final second = await apply(const OrderPatchProposal(productQuery: 'エスプレッソ'), first.draft);

      expect(second.draft.productId, 3);
      expect(second.draft.temperatureTypeId, 1); // HOT のみなので自動選択
      expect(second.draft.sizeId, isNull);
      expect(second.draft.unitPrice, isNull);
    });

    test('存在しない商品・店舗はメッセージで伝えること', () async {
      final result = await apply(
        const OrderPatchProposal(productQuery: 'フラペチーノ', storeQuery: '札幌'),
      );

      expect(result.draft.product, isNull);
      expect(result.draft.storeNumber, isNull);
      expect(result.reply, contains('「フラペチーノ」はメニューに見つかりませんでした'));
      expect(result.reply, contains('「札幌」に当てはまる店舗が見つかりませんでした'));
    });

    test('複数の店舗に当てはまる場合は、一致した店舗をすべて返して選び直しを求めること', () async {
      final result = await apply(const OrderPatchProposal(storeQuery: '駅前'));

      expect(result.draft.storeNumber, isNull);
      expect(result.needsClarification, isTrue);
      expect(result.reply, '「駅前」に当てはまる店舗が複数あります。どちらの店舗ですか？');
      expect(result.choices, isEmpty);
      expect(result.ambiguousStores.map((s) => s.storeName), ['仙台駅前店', '大阪駅前店']);
    });

    test('商品と店舗の両方が曖昧な場合は、商品の聞き返しだけを先に出すこと', () async {
      final result = await apply(const OrderPatchProposal(productQuery: 'ラテ', storeQuery: '駅前'));

      expect(result.needsClarification, isTrue);
      expect(result.choices, ['カフェラテ', '抹茶ラテ']);
      expect(result.ambiguousStores, isEmpty);
    });

    test('範囲外の数量は適用しないこと', () async {
      final result = await apply(const OrderPatchProposal(quantity: 99));

      expect(result.draft.quantity, 1);
      expect(result.reply, contains('数量は1〜10個'));
    });

    test('未対応の指定を返信に含めること', () async {
      final result = await apply(
        const OrderPatchProposal(productQuery: 'カフェラテ', unsupportedRequests: ['ミルクの変更']),
      );

      expect(result.reply, contains('次の指定にはまだ対応していないため、反映していません：ミルクの変更'));
    });

    test('複数の未対応の指定は読点でつなぐこと', () async {
      final result = await apply(
        const OrderPatchProposal(unsupportedRequests: ['ミルクの変更', 'ホイップの追加・変更']),
      );

      expect(result.reply, contains('反映していません：ミルクの変更、ホイップの追加・変更'));
    });

    test('変わった項目を、返信の先頭に要約すること', () async {
      final first = await apply(
        const OrderPatchProposal(
          productQuery: 'カフェラテ',
          temperature: TemperatureHint.ice,
          sizeName: 'Grande',
        ),
      );
      final second = await apply(
        const OrderPatchProposal(temperature: TemperatureHint.hot),
        first.draft,
      );

      expect(first.reply.split('\n').first, '内容を更新しました（商品：カフェラテ、温度：アイス、サイズ：Grande）');
      expect(second.reply.split('\n').first, '内容を更新しました（温度：アイス → ホット）');
    });

    test('何も変わらなければ、要約を付けないこと', () async {
      final result = await apply(const OrderPatchProposal());

      expect(result.reply, isNot(contains('内容を更新しました')));
    });

    test('商品を変えて温度・サイズが選び直しになった場合も、要約に含めること', () async {
      final first = await apply(
        const OrderPatchProposal(
          productQuery: 'カフェラテ',
          temperature: TemperatureHint.ice,
          sizeName: 'GG',
        ),
      );
      final second = await apply(const OrderPatchProposal(productQuery: 'エスプレッソ'), first.draft);

      expect(
        second.reply.split('\n').first,
        '内容を更新しました（商品：カフェラテ → エスプレッソ、温度：アイス → ホット、サイズ：GG → 未選択）',
      );
    });

    test('describeChanges は未選択に戻った項目を「→ 未選択」で表すこと', () async {
      final filled = (await apply(
        const OrderPatchProposal(productQuery: 'カフェラテ', sizeName: 'Grande', quantity: 2),
      )).draft;
      final restored = await apply(const OrderPatchProposal(productQuery: 'カフェラテ'));

      expect(OrderDraftResolver.describeChanges(filled, restored.draft), [
        'サイズ：Grande → 未選択',
        '数量：2 → 1',
      ]);
      expect(OrderDraftResolver.describeChanges(filled, filled), isEmpty);
    });

    test('isChanged は内容が同じなら false、1項目でも違えば true を返すこと', () async {
      final base = (await apply(const OrderPatchProposal(productQuery: 'カフェラテ'))).draft;
      final same = (await apply(const OrderPatchProposal(productQuery: 'カフェラテ'), base)).draft;
      final changed = (await apply(const OrderPatchProposal(quantity: 3), base)).draft;

      expect(OrderDraftResolver.isChanged(base, same), isFalse);
      expect(OrderDraftResolver.isChanged(base, changed), isTrue);
    });

    test('askField は未決定の項目の先頭を返し、すべて決まっていれば null を返すこと', () async {
      final empty = await apply(const OrderPatchProposal());
      final ready = await apply(
        const OrderPatchProposal(
          productQuery: 'カフェラテ',
          temperature: TemperatureHint.ice,
          sizeName: 'Grande',
          storeQuery: '新宿',
          usage: OrderType.toGo,
        ),
      );

      expect(OrderDraftResolver.askField(empty.draft), DraftField.product);
      expect(OrderDraftResolver.askField(ready.draft), isNull);
    });

    test('販売停止などで商品詳細が取れない場合は適用しないこと', () async {
      final unavailable = OrderDraftResolver(loadProductDetail: (_) async => null);
      final result = await unavailable.apply(
        draft: const OrderDraft(),
        proposal: const OrderPatchProposal(productQuery: 'カフェラテ'),
        catalog: catalog,
      );

      expect(result.draft.product, isNull);
      expect(result.reply, contains('現在ご注文いただけません'));
    });

    test('次の質問は未決定の項目の順に行うこと', () async {
      final result = await apply(const OrderPatchProposal(productQuery: 'カフェラテ'));

      expect(result.reply, contains('ホットとアイスのどちらにしますか'));
      expect(result.choices, ['ホット', 'アイス']);
    });

    test('商品が複数に当てはまる場合は、選び直してもらう必要があると返すこと', () async {
      final result = await apply(const OrderPatchProposal(productQuery: 'ラテ'));

      expect(result.needsClarification, isTrue);
      expect(result.choices, ['カフェラテ', '抹茶ラテ']);
    });

    test('次の質問への選択肢は、選び直しの対象にしないこと', () async {
      final result = await apply(const OrderPatchProposal(productQuery: 'カフェラテ'));

      expect(result.needsClarification, isFalse);
    });

    group('isGenericStoreQuery', () {
      test('場所の目安を表す一般語は true を返すこと', () {
        for (final query in OrderDraftResolver.genericStoreTerms) {
          expect(OrderDraftResolver.isGenericStoreQuery(query), isTrue, reason: query);
        }
      });

      test('空白や「の店」「のお店」「店」「あたり」などの付随語を除いて判定すること', () {
        for (final query in ['近くの店', '近くのお店', '駅前の店', '駅前店', '駅前あたり', '最寄りのお店', ' 駅前 ', '駅　前']) {
          expect(OrderDraftResolver.isGenericStoreQuery(query), isTrue, reason: query);
        }
      });

      test('店名の一部になりうる語や、店名そのものは false を返すこと', () {
        for (final query in ['新宿', '東京新宿店', '仙台駅前', '仙台駅前店', '舞浜駅前店', '駅前8号店', '', '店', 'の店']) {
          expect(OrderDraftResolver.isGenericStoreQuery(query), isFalse, reason: query);
        }
      });
    });

    group('場所の目安を表す一般語の店舗指定', () {
      Future<DraftUpdateResult> applyStore(String storeQuery, {required bool nearest}) {
        return resolver.apply(
          draft: const OrderDraft(),
          proposal: OrderPatchProposal(storeQuery: storeQuery),
          catalog: catalog,
          nearestStoresAvailable: nearest,
        );
      }

      test('近い店舗を提案できるときは、名前の一致を使わず、近い順の提案を求めること', () async {
        final result = await applyStore('駅前', nearest: true);

        expect(result.nearestStoreRequested, isTrue);
        expect(result.needsClarification, isTrue);
        expect(result.reply, '現在地から近い店舗です。どちらの店舗ですか？');
        expect(result.ambiguousStores, isEmpty);
        expect(result.choices, isEmpty);
        expect(result.draft.storeNumber, isNull);
      });

      test('名前に含まれない一般語でも、近い店舗を提案できるときは提案を求めること', () async {
        final result = await applyStore('近くの店', nearest: true);

        expect(result.nearestStoreRequested, isTrue);
        expect(result.reply, OrderDraftResolver.nearestStoreQuestion);
      });

      test('名前の一致が1件だけでも、勝手に選ばず近い順の提案を求めること', () async {
        final single = OrderCatalog(
          products: catalog.products,
          stores: const [CatalogStore(storeNumber: '0002', storeName: '仙台駅前店')],
        );

        final result = await resolver.apply(
          draft: const OrderDraft(),
          proposal: const OrderPatchProposal(storeQuery: '駅前'),
          catalog: single,
          nearestStoresAvailable: true,
        );

        expect(result.nearestStoreRequested, isTrue);
        expect(result.draft.storeNumber, isNull);
      });

      test('近い店舗を提案できないときは、従来どおり名前の一致で聞き返すこと', () async {
        final result = await applyStore('駅前', nearest: false);

        expect(result.nearestStoreRequested, isFalse);
        expect(result.reply, '「駅前」に当てはまる店舗が複数あります。どちらの店舗ですか？');
        expect(result.ambiguousStores.map((s) => s.storeName), ['仙台駅前店', '大阪駅前店']);
      });

      test('近い店舗を提案できず名前にも含まれない語のときは、見つからない旨を伝えること', () async {
        final result = await applyStore('近く', nearest: false);

        expect(result.nearestStoreRequested, isFalse);
        expect(result.reply, contains('「近く」に当てはまる店舗が見つかりませんでした。'));
      });

      test('店名の一部になりうる語は、近い店舗を提案できても名前の一致で絞ること', () async {
        final shinjuku = await applyStore('新宿', nearest: true);
        final sendai = await applyStore('仙台駅前', nearest: true);

        expect(shinjuku.nearestStoreRequested, isFalse);
        expect(shinjuku.draft.storeNumber, '0003');
        expect(sendai.nearestStoreRequested, isFalse);
        expect(sendai.draft.storeNumber, '0002');
      });

      test('商品も曖昧なときは商品の聞き返しを先にし、近い順の提案は求めないこと', () async {
        final result = await resolver.apply(
          draft: const OrderDraft(),
          proposal: const OrderPatchProposal(productQuery: 'ラテ', storeQuery: '駅前'),
          catalog: catalog,
          nearestStoresAvailable: true,
        );

        expect(result.needsClarification, isTrue);
        expect(result.choices, ['カフェラテ', '抹茶ラテ']);
        expect(result.nearestStoreRequested, isFalse);
      });
    });

    group('サイズの指定', () {
      // スモールラテ: 最小のサイズが Short ではなく Small と登録されている商品
      final smallLatte = ProductDetail(
        id: 20,
        name: 'スモールラテ',
        description: '',
        temperatureTypeList: const ['HOT', 'ICE'],
        temperatureTypeIds: const [1, 2],
        sizeList: const ['Small', 'Tall', 'Grande', 'GG'],
        sizeIds: const [11, 12, 13, 14],
        price: const [380, 430, 480, 530],
      );
      const sizeCatalog = OrderCatalog(
        products: [
          CatalogProduct(id: 12, name: 'カフェラテ'),
          CatalogProduct(id: 20, name: 'スモールラテ'),
        ],
        stores: [CatalogStore(storeNumber: '0003', storeName: '東京新宿店')],
      );
      final sizeResolver = OrderDraftResolver(
        loadProductDetail: (id) async => {12: cafeLatte, 20: smallLatte}[id],
      );

      Future<DraftUpdateResult> applySize(OrderPatchProposal proposal, [OrderDraft? draft]) {
        return sizeResolver.apply(
          draft: draft ?? const OrderDraft(),
          proposal: proposal,
          catalog: sizeCatalog,
        );
      }

      // 商品だけが決まった下書き
      Future<OrderDraft> draftWith(String productName) async {
        return (await applySize(OrderPatchProposal(productQuery: productName))).draft;
      }

      group('相対的な指定', () {
        test('商品が決まっていれば、最小は商品のサイズ一覧の先頭に解決すること', () async {
          final result = await applySize(
            const OrderPatchProposal(sizeName: OrderDraftResolver.smallestSize),
            await draftWith('カフェラテ'),
          );

          expect(result.draft.sizeName, 'Short');
          expect(result.draft.sizeId, 1);
          expect(result.draft.unitPrice, 400);
          expect(result.draft.sizeHint, isNull);
          expect(result.needsSizeChoice, isFalse);
        });

        test('商品が決まっていれば、最大は商品のサイズ一覧の末尾に解決すること', () async {
          final result = await applySize(
            const OrderPatchProposal(sizeName: OrderDraftResolver.largestSize),
            await draftWith('カフェラテ'),
          );

          expect(result.draft.sizeName, 'GG');
          expect(result.draft.sizeId, 4);
          expect(result.draft.unitPrice, 550);
          expect(result.draft.sizeHint, isNull);
        });

        test('サイズの並びが小さい順でない商品でも、最小・最大はサイズIDで決まること', () async {
          // 取得順に依存しない（先頭が最小とは限らない）
          final shuffledLatte = ProductDetail(
            id: 21,
            name: '並び替えラテ',
            description: '',
            temperatureTypeList: const ['HOT'],
            temperatureTypeIds: const [1],
            sizeList: const ['Grande', 'Short', 'GG', 'Tall'],
            sizeIds: const [3, 1, 4, 2],
            price: const [480, 400, 550, 450],
          );
          const shuffledCatalog = OrderCatalog(
            products: [CatalogProduct(id: 21, name: '並び替えラテ')],
            stores: [CatalogStore(storeNumber: '0003', storeName: '東京新宿店')],
          );
          final shuffledResolver = OrderDraftResolver(
            loadProductDetail: (id) async => id == 21 ? shuffledLatte : null,
          );
          final draft = (await shuffledResolver.apply(
            draft: const OrderDraft(),
            proposal: const OrderPatchProposal(productQuery: '並び替えラテ'),
            catalog: shuffledCatalog,
          )).draft;

          final smallest = await shuffledResolver.apply(
            draft: draft,
            proposal: const OrderPatchProposal(sizeName: OrderDraftResolver.smallestSize),
            catalog: shuffledCatalog,
          );
          final largest = await shuffledResolver.apply(
            draft: draft,
            proposal: const OrderPatchProposal(sizeName: OrderDraftResolver.largestSize),
            catalog: shuffledCatalog,
          );

          expect(smallest.draft.sizeName, 'Short');
          expect(smallest.draft.unitPrice, 400);
          expect(largest.draft.sizeName, 'GG');
          expect(largest.draft.unitPrice, 550);
        });

        test('先頭のサイズが Small の商品では、最小は Small に解決すること', () async {
          final result = await applySize(
            const OrderPatchProposal(sizeName: OrderDraftResolver.smallestSize),
            await draftWith('スモールラテ'),
          );

          expect(result.draft.sizeName, 'Small');
          expect(result.draft.sizeId, 11);
          expect(result.draft.unitPrice, 380);
        });

        test('商品と同時に指定したときも、その商品のサイズに解決すること', () async {
          final result = await applySize(
            const OrderPatchProposal(
              productQuery: 'スモールラテ',
              sizeName: OrderDraftResolver.largestSize,
            ),
          );

          expect(result.draft.sizeName, 'GG');
          expect(result.draft.sizeId, 14);
        });

        test('商品が未確定の間はヒントとして保持し、受付済みとして伝え、商品確定時に解決すること', () async {
          final first = await applySize(
            const OrderPatchProposal(sizeName: OrderDraftResolver.smallestSize),
          );

          expect(first.draft.sizeHint, OrderDraftResolver.smallestSize);
          expect(first.draft.sizeName, isNull);
          // 内部の値（最小）ではなく、言い換えた表示で伝える
          expect(first.reply, contains('一番小さいサイズは商品が決まったら反映します。'));
          expect(first.reply, isNot(contains(OrderDraftResolver.smallestSize)));

          final second = await applySize(
            const OrderPatchProposal(productQuery: 'スモールラテ'),
            first.draft,
          );

          expect(second.draft.sizeName, 'Small');
          expect(second.draft.sizeId, 11);
          expect(second.draft.sizeHint, isNull);
          expect(second.reply, isNot(contains(OrderDraftResolver.smallestSize)));
        });

        test('すでにサイズを選んでいても、最小で選び直せること', () async {
          final grande = await applySize(
            const OrderPatchProposal(productQuery: 'カフェラテ', sizeName: 'Grande'),
          );

          final result = await applySize(
            const OrderPatchProposal(sizeName: OrderDraftResolver.smallestSize),
            grande.draft,
          );

          expect(result.draft.sizeName, 'Short');
          expect(result.reply, contains('サイズ：Grande → Short'));
        });
      });

      group('別名', () {
        test('Short は、Small と登録された商品の Small に解決すること', () async {
          final result = await applySize(
            const OrderPatchProposal(sizeName: 'Short'),
            await draftWith('スモールラテ'),
          );

          expect(result.draft.sizeName, 'Small');
          expect(result.draft.sizeId, 11);
          expect(result.needsSizeChoice, isFalse);
        });

        test('Small は、Short と登録された商品の Short に解決すること', () async {
          final result = await applySize(
            const OrderPatchProposal(sizeName: 'Small'),
            await draftWith('カフェラテ'),
          );

          expect(result.draft.sizeName, 'Short');
          expect(result.draft.sizeId, 1);
        });

        test('大文字小文字を無視して照合し、Tall / Grande / GG は従来どおりであること', () async {
          final draft = await draftWith('スモールラテ');

          final small = await applySize(const OrderPatchProposal(sizeName: 'small'), draft);
          final tall = await applySize(const OrderPatchProposal(sizeName: 'tall'), draft);
          final grande = await applySize(const OrderPatchProposal(sizeName: 'GRANDE'), draft);
          final gg = await applySize(const OrderPatchProposal(sizeName: 'gg'), draft);

          expect(small.draft.sizeName, 'Small');
          expect(tall.draft.sizeName, 'Tall');
          expect(grande.draft.sizeName, 'Grande');
          expect(gg.draft.sizeName, 'GG');
        });
      });

      group('選べないサイズ', () {
        test('商品に無いサイズは反映せず、案内のあとにサイズの選択肢を求めること', () async {
          final result = await applySize(
            const OrderPatchProposal(sizeName: 'Venti'),
            await draftWith('カフェラテ'),
          );

          expect(result.draft.sizeId, isNull);
          expect(result.draft.sizeHint, isNull);
          expect(result.needsSizeChoice, isTrue);
          expect(result.needsClarification, isFalse);
          expect(result.choices, ['Short', 'Tall', 'Grande', 'GG']);
          expect(result.reply, contains('カフェラテのサイズはShort・Tall・Grande・GGからお選びください。'));
          // 選択肢はサイズなので、温度など別の項目の質問は重ねない
          expect(result.reply, isNot(contains('どちらにしますか')));
        });

        test('次に聞く項目がサイズのときは、従来どおり「サイズはどれにしますか？」を続けること', () async {
          final result = await applySize(
            const OrderPatchProposal(
              productQuery: 'カフェラテ',
              temperature: TemperatureHint.ice,
              sizeName: 'Venti',
            ),
          );

          expect(result.needsSizeChoice, isTrue);
          expect(result.reply, contains('からお選びください。'));
          expect(result.reply, contains('サイズはどれにしますか？'));
          expect(result.choices, ['Short', 'Tall', 'Grande', 'GG']);
        });

        test('すでに選んだサイズは変えず、案内のあとにサイズの選択肢を求めること', () async {
          final grande = await applySize(
            const OrderPatchProposal(
              productQuery: 'カフェラテ',
              temperature: TemperatureHint.ice,
              sizeName: 'Grande',
            ),
          );

          final result = await applySize(const OrderPatchProposal(sizeName: 'Venti'), grande.draft);

          expect(result.draft.sizeName, 'Grande');
          expect(result.needsSizeChoice, isTrue);
          expect(result.reply, contains('からお選びください。'));
          expect(result.reply, isNot(contains('受け取る店舗')));
        });

        test('サイズを選べたときは、サイズの選択肢を求めないこと', () async {
          final result = await applySize(
            const OrderPatchProposal(sizeName: 'Tall'),
            await draftWith('カフェラテ'),
          );

          expect(result.needsSizeChoice, isFalse);
        });
      });
    });
  });
}
