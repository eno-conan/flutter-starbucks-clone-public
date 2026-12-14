import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/order_type.dart';
import 'package:testingapp/core/models/conversational_order.dart';
import 'package:testingapp/core/models/product_detail.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/order_draft_resolver.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/order_turn_responder.dart';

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
  final details = {cafeLatte.id: cafeLatte};

  const catalog = OrderCatalog(
    products: [
      CatalogProduct(id: 12, name: 'カフェラテ', category: 'ラテ'),
      CatalogProduct(id: 2, name: '抹茶ラテ', category: 'ラテ'),
      CatalogProduct(id: 3, name: 'エスプレッソ', category: 'コーヒー'),
      CatalogProduct(id: 20, name: 'ロイヤルミルクティー', category: 'ティー'),
      CatalogProduct(id: 21, name: 'アールグレイ', category: 'ティー'),
    ],
    stores: [
      CatalogStore(storeNumber: '0003', storeName: '東京新宿店'),
      CatalogStore(storeNumber: '0002', storeName: '仙台駅前店'),
      CatalogStore(storeNumber: '0010', storeName: '大阪駅前店'),
    ],
  );

  final resolver = OrderDraftResolver(loadProductDetail: (id) async => details[id]);
  final responder = OrderTurnResponder(resolver: resolver);

  Future<OrderTurn> respond(
    OrderInterpretation interpretation, {
    OrderDraft draft = const OrderDraft(),
    OrderDraft? undoTarget,
    OrderCatalog orderCatalog = catalog,
    bool nearestStoresAvailable = false,
  }) {
    return responder.respond(
      interpretation: interpretation,
      draft: draft,
      catalog: orderCatalog,
      undoTarget: undoTarget,
      nearestStoresAvailable: nearestStoresAvailable,
    );
  }

  // 指定した変更案を適用した下書き
  Future<OrderDraft> draftOf(OrderPatchProposal proposal, [OrderDraft? base]) async {
    final result = await resolver.apply(
      draft: base ?? const OrderDraft(),
      proposal: proposal,
      catalog: catalog,
    );
    return result.draft;
  }

  // 全項目が揃った下書き
  Future<OrderDraft> readyDraft() {
    return draftOf(
      const OrderPatchProposal(
        productQuery: 'カフェラテ',
        temperature: TemperatureHint.ice,
        sizeName: 'Grande',
        storeQuery: '新宿',
        usage: OrderType.toGo,
      ),
    );
  }

  OrderInterpretation question(
    QuestionTopic topic, {
    String? categoryQuery,
    OrderPatchProposal proposal = const OrderPatchProposal(),
  }) {
    return OrderInterpretation(
      proposal: proposal,
      intent: OrderIntent.question,
      questionTopic: topic,
      categoryQuery: categoryQuery,
    );
  }

  group('OrderTurnResponder', () {
    group('order', () {
      test('変更案を適用し、変更前の下書きを積む操作を返すこと', () async {
        final turn = await respond(
          const OrderInterpretation(
            proposal: OrderPatchProposal(productQuery: 'カフェラテ', temperature: TemperatureHint.ice),
          ),
        );

        expect(turn.draft.productId, 12);
        expect(turn.draft.temperatureName, 'アイス');
        expect(turn.undoAction, UndoAction.push);
        expect(turn.reply, contains('内容を更新しました（商品：カフェラテ、温度：アイス）'));
        expect(turn.reply, contains('サイズはどれにしますか？'));
        expect(turn.askTarget, EditTarget.size);
        expect(turn.needsClarification, isFalse);
      });

      test('サイズを選び済みでも、選べないサイズを言われたらサイズの選択肢を求めること', () async {
        final draft = await readyDraft();

        final turn = await respond(
          const OrderInterpretation(proposal: OrderPatchProposal(sizeName: 'Venti')),
          draft: draft,
        );

        // 次に聞く項目は無い（すべて決まっている）が、案内に合わせてサイズの選択肢を出す
        expect(turn.reply, contains('カフェラテのサイズはShort・Tall・Grande・GGからお選びください。'));
        expect(turn.askTarget, EditTarget.size);
        expect(turn.draft.sizeName, 'Grande');
        expect(turn.needsClarification, isFalse);
        expect(turn.undoAction, UndoAction.none);
      });

      test('別の項目が未決定でも、選べないサイズを言われたらサイズの選択肢を求めること', () async {
        final turn = await respond(
          const OrderInterpretation(
            proposal: OrderPatchProposal(productQuery: 'カフェラテ', sizeName: 'Venti'),
          ),
        );

        // 次に聞く項目は温度だが、案内（サイズ）と選択肢を合わせる
        expect(turn.askTarget, EditTarget.size);
        expect(turn.reply, contains('からお選びください。'));
        expect(turn.reply, isNot(contains('どちらにしますか')));
      });

      test('相対的なサイズの指定は、商品の先頭・末尾のサイズに解決し、選択肢は求めないこと', () async {
        final turn = await respond(
          const OrderInterpretation(
            proposal: OrderPatchProposal(
              productQuery: 'カフェラテ',
              sizeName: OrderDraftResolver.smallestSize,
            ),
          ),
        );

        expect(turn.draft.sizeName, 'Short');
        expect(turn.askTarget, EditTarget.temperature);
      });

      test('下書きが変わらなければ、積む操作は返さないこと', () async {
        final turn = await respond(const OrderInterpretation());

        expect(turn.undoAction, UndoAction.none);
        expect(turn.reply, contains('読み取れませんでした'));
        expect(turn.askTarget, EditTarget.product);
      });

      test('曖昧な指定は選び直しを求め、次の質問の対象は返さないこと', () async {
        final turn = await respond(
          const OrderInterpretation(proposal: OrderPatchProposal(productQuery: 'ラテ')),
        );

        expect(turn.needsClarification, isTrue);
        expect(turn.choices, ['カフェラテ', '抹茶ラテ']);
        expect(turn.ambiguousStores, isEmpty);
        expect(turn.askTarget, isNull);
      });

      test('店舗名が曖昧なときは、一致した店舗をすべて返し、文字列の選択肢は返さないこと', () async {
        final turn = await respond(
          const OrderInterpretation(proposal: OrderPatchProposal(storeQuery: '駅前')),
        );

        expect(turn.needsClarification, isTrue);
        expect(turn.reply, '「駅前」に当てはまる店舗が複数あります。どちらの店舗ですか？');
        expect(turn.choices, isEmpty);
        expect(turn.ambiguousStores.map((s) => s.storeName), ['仙台駅前店', '大阪駅前店']);
        expect(turn.nearestStoreRequested, isFalse);
        expect(turn.askTarget, isNull);
      });

      test('店舗の指定が一般語で近い店舗を提案できるときは、近い順の提案を求め、店舗は選ばないこと', () async {
        final turn = await respond(
          const OrderInterpretation(proposal: OrderPatchProposal(storeQuery: '駅前')),
          nearestStoresAvailable: true,
        );

        expect(turn.nearestStoreRequested, isTrue);
        expect(turn.needsClarification, isTrue);
        expect(turn.reply, '現在地から近い店舗です。どちらの店舗ですか？');
        expect(turn.ambiguousStores, isEmpty);
        expect(turn.choices, isEmpty);
        expect(turn.draft.storeNumber, isNull);
        expect(turn.askTarget, isNull);
      });

      test('店舗の指定が一般語でも、近い店舗を提案できないときは名前の一致で聞き返すこと', () async {
        final turn = await respond(
          const OrderInterpretation(proposal: OrderPatchProposal(storeQuery: '駅前')),
        );

        expect(turn.nearestStoreRequested, isFalse);
        expect(turn.reply, '「駅前」に当てはまる店舗が複数あります。どちらの店舗ですか？');
        expect(turn.ambiguousStores.map((s) => s.storeName), ['仙台駅前店', '大阪駅前店']);
      });
    });

    group('editField', () {
      test('下書きを変えず、どの項目に変更するかを聞いてその項目の選択肢を求めること', () async {
        final draft = await readyDraft();

        final turn = await respond(
          const OrderInterpretation(intent: OrderIntent.editField, targetField: EditTarget.store),
          draft: draft,
        );

        expect(turn.reply, 'どの店舗に変更しますか？');
        expect(turn.askTarget, EditTarget.store);
        expect(turn.draft, same(draft));
        expect(turn.undoAction, UndoAction.none);
      });

      test('商品が未定のまま温度・サイズを変えたいときは、先に商品を選んでもらうこと', () async {
        final turn = await respond(
          const OrderInterpretation(
            intent: OrderIntent.editField,
            targetField: EditTarget.temperature,
          ),
        );

        expect(turn.reply, '温度を変更するには、先に商品を選んでください。');
        expect(turn.askTarget, EditTarget.product);
      });

      test('項目が分からないときは、次の質問を続けること', () async {
        final turn = await respond(const OrderInterpretation(intent: OrderIntent.editField));

        expect(turn.reply, contains('ご注文の商品を教えてください'));
        expect(turn.askTarget, EditTarget.product);
      });
    });

    group('undo', () {
      test('取り消せる下書きがあれば戻し、戻した内容を伝えて下書き履歴から取り出す操作を返すこと', () async {
        final previous = await draftOf(const OrderPatchProposal(productQuery: 'カフェラテ'));
        final current = await draftOf(const OrderPatchProposal(sizeName: 'Grande'), previous);

        final turn = await respond(
          const OrderInterpretation(intent: OrderIntent.undo),
          draft: current,
          undoTarget: previous,
        );

        expect(turn.draft, same(previous));
        expect(turn.reply, startsWith('直前の変更を取り消しました（サイズ：Grande → 未選択）'));
        expect(turn.reply, contains('ホットとアイスのどちらにしますか？'));
        expect(turn.undoAction, UndoAction.pop);
        expect(turn.askTarget, EditTarget.temperature);
      });

      test('取り消せる変更が無ければ、下書きを変えずにその旨を伝えること', () async {
        final draft = await draftOf(const OrderPatchProposal(productQuery: 'カフェラテ'));

        const undo = OrderInterpretation(intent: OrderIntent.undo);

        final turn = await respond(undo, draft: draft);

        expect(turn.draft, same(draft));
        expect(turn.reply, startsWith('取り消せる変更はありません。'));
        expect(turn.undoAction, UndoAction.none);
      });
    });

    group('question', () {
      test('メニューの質問は、カテゴリで照合した商品を選択肢にし、次の質問は続けないこと', () async {
        final turn = await respond(question(QuestionTopic.menu, categoryQuery: 'ティー'));

        expect(turn.productChips, ['ロイヤルミルクティー', 'アールグレイ']);
        expect(turn.showProductPicker, isTrue);
        expect(turn.reply, '「ティー」に当てはまる商品は2件あります。選ぶとご注文に進めます。');
        expect(turn.askTarget, isNull);
        expect(turn.draft.missingFields, isNotEmpty);
        expect(turn.undoAction, UndoAction.none);
      });

      test('カテゴリが無ければ商品名で照合すること', () async {
        final turn = await respond(
          question(QuestionTopic.menu, proposal: const OrderPatchProposal(productQuery: 'エスプレ')),
        );

        expect(turn.productChips, ['エスプレッソ']);
      });

      test('商品名だけ（カテゴリ無し）の質問は、部分一致の商品を選択肢にすること', () async {
        const withMelon = OrderCatalog(
          products: [
            CatalogProduct(id: 30, name: 'メロンジュース', category: 'ジュース'),
            CatalogProduct(id: 20, name: 'ロイヤルミルクティー', category: 'ティー'),
          ],
          stores: [],
        );

        final turn = await respond(
          question(QuestionTopic.menu, proposal: const OrderPatchProposal(productQuery: 'メロン')),
          orderCatalog: withMelon,
        );

        expect(turn.productChips, ['メロンジュース']);
        expect(turn.showProductPicker, isTrue);
        expect(turn.reply, '「メロン」に当てはまる商品は1件あります。選ぶとご注文に進めます。');
        expect(turn.askTarget, isNull);
      });

      test('カテゴリも商品名も無い質問は、一覧から選ぶ案内だけを返すこと', () async {
        final turn = await respond(question(QuestionTopic.menu));

        expect(turn.productChips, isEmpty);
        expect(turn.showProductPicker, isTrue);
        expect(turn.reply, 'メニューは「ほかの商品を選ぶ」から一覧で選べます。');
      });

      test('当てはまる商品が8件を超えるときは、8件に絞って件数を伝えること', () async {
        final many = OrderCatalog(
          products: [
            for (var i = 0; i < 10; i++)
              CatalogProduct(id: 100 + i, name: 'コーヒー$i', category: 'コーヒー'),
          ],
          stores: const [],
        );

        final turn = await respond(
          question(QuestionTopic.menu, categoryQuery: 'コーヒー'),
          orderCatalog: many,
        );

        expect(turn.productChips.length, OrderTurnResponder.maxAnswerChips);
        expect(turn.reply, contains('10件あります'));
        expect(turn.reply, contains('主なものを表示します'));
      });

      test('当てはまる商品が無ければ、見つからない旨と一覧から選ぶ操作だけを返すこと', () async {
        final turn = await respond(question(QuestionTopic.menu, categoryQuery: 'お酒'));

        expect(turn.productChips, isEmpty);
        expect(turn.showProductPicker, isTrue);
        expect(turn.reply, '「お酒」に当てはまる商品は見つかりませんでした。');
      });

      test('店舗の質問は、照合した店舗を選択肢にすること', () async {
        final turn = await respond(
          question(QuestionTopic.store, proposal: const OrderPatchProposal(storeQuery: '駅前')),
        );

        expect(turn.storeChips.map((s) => s.storeName), ['仙台駅前店', '大阪駅前店']);
        expect(turn.showStorePicker, isTrue);
        expect(turn.reply, '「駅前」に当てはまる店舗は2件あります。選ぶとご注文に進めます。');
        expect(turn.askTarget, isNull);
      });

      test('当てはまる店舗が無ければ、見つからない旨と一覧から選ぶ操作を返すこと', () async {
        final turn = await respond(
          question(QuestionTopic.store, proposal: const OrderPatchProposal(storeQuery: '池袋')),
        );

        expect(turn.storeChips, isEmpty);
        expect(turn.showStorePicker, isTrue);
        expect(turn.reply, '「池袋」に当てはまる店舗は見つかりませんでした。');
      });

      test('店舗名が無い店舗の質問は、店舗の選択肢を求めること', () async {
        final turn = await respond(question(QuestionTopic.store));

        expect(turn.askTarget, EditTarget.store);
        expect(turn.storeChips, isEmpty);
      });

      test('価格の質問は決まった文面で答え、次の質問を続けること', () async {
        final turn = await respond(question(QuestionTopic.price));

        expect(turn.reply, startsWith('価格は注文確認画面で表示されます。'));
        expect(turn.reply, contains('ご注文の商品を教えてください'));
        expect(turn.askTarget, EditTarget.product);
      });

      test('それ以外の質問は答えられない旨を伝え、次の質問を続けること', () async {
        final turn = await respond(question(QuestionTopic.other));

        expect(turn.reply, startsWith('その内容にはお答えできません。'));
        expect(turn.askTarget, EditTarget.product);
      });

      test('質問は下書きを変えないこと', () async {
        final draft = await readyDraft();

        final turn = await respond(question(QuestionTopic.price), draft: draft);

        expect(turn.draft, same(draft));
        expect(turn.undoAction, UndoAction.none);
      });
    });

    group('proceed', () {
      test('揃っていれば、ボタンから進める旨を伝え、下書きは変えないこと', () async {
        final draft = await readyDraft();
        const proceed = OrderInterpretation(intent: OrderIntent.proceed);

        final turn = await respond(proceed, draft: draft);

        expect(turn.reply, '下のボタンから注文確認へ進めます。');
        expect(turn.askTarget, isNull);
        expect(turn.draft, same(draft));
      });

      test('未入力の項目があれば、足りない項目と次の質問を伝えること', () async {
        final draft = await draftOf(const OrderPatchProposal(productQuery: 'カフェラテ'));
        const proceed = OrderInterpretation(intent: OrderIntent.proceed);

        final turn = await respond(proceed, draft: draft);

        expect(turn.reply, contains('注文確認へ進むには、温度・サイズ・店舗・利用方法の指定が必要です。'));
        expect(turn.reply, contains('ホットとアイスのどちらにしますか？'));
        expect(turn.askTarget, EditTarget.temperature);
      });
    });

    group('addItem', () {
      const guide = '1回の注文で選べる商品は1つです。この内容を注文確認に反映すると、続けて別の商品を追加できます。';

      test('商品があり完成しているときは、下書きを変えず、反映すれば続けて追加できる旨とボタンを案内すること', () async {
        final draft = await readyDraft();

        const addItem = OrderInterpretation(intent: OrderIntent.addItem);

        final turn = await respond(addItem, draft: draft);

        expect(turn.draft, same(draft));
        expect(turn.reply.split('\n'), [guide, '下のボタンから注文確認へ進めます。']);
        expect(turn.askTarget, isNull);
        expect(turn.undoAction, UndoAction.none);
        expect(turn.needsClarification, isFalse);
      });

      test('商品があり未完成のときは、下書きを変えず、案内のあとに次の質問を続けること', () async {
        final draft = await draftOf(const OrderPatchProposal(productQuery: 'カフェラテ'));

        const addItem = OrderInterpretation(intent: OrderIntent.addItem);

        final turn = await respond(addItem, draft: draft);

        expect(turn.draft, same(draft));
        expect(turn.reply.split('\n'), [guide, 'ホットとアイスのどちらにしますか？']);
        expect(turn.askTarget, EditTarget.temperature);
        expect(turn.undoAction, UndoAction.none);
      });

      test('商品名が付いていても、今の商品は差し替えないこと', () async {
        final draft = await draftOf(const OrderPatchProposal(productQuery: 'カフェラテ'));

        final turn = await respond(
          const OrderInterpretation(
            proposal: OrderPatchProposal(productQuery: 'アールグレイ'),
            intent: OrderIntent.addItem,
          ),
          draft: draft,
        );

        expect(turn.draft, same(draft));
        expect(turn.draft.productId, 12);
        expect(turn.reply, startsWith(guide));
        expect(turn.undoAction, UndoAction.none);
      });

      test('reply が付いていても使わないこと', () async {
        final draft = await readyDraft();

        final turn = await respond(
          const OrderInterpretation(intent: OrderIntent.addItem, reply: 'こんにちは'),
          draft: draft,
        );

        expect(turn.reply, isNot(contains('こんにちは')));
      });

      test('商品が無いときは、追加する商品を聞いて、商品の選択肢を求めること', () async {
        const draft = OrderDraft(storeNumber: '0003', storeName: '東京新宿店', usage: OrderType.toGo);

        const addItem = OrderInterpretation(intent: OrderIntent.addItem);

        final turn = await respond(addItem, draft: draft);

        expect(turn.reply, '追加する商品を教えてください。');
        expect(turn.askTarget, EditTarget.product);
        expect(turn.draft, same(draft));
        expect(turn.undoAction, UndoAction.none);
      });

      test('商品が無く商品名が付いているときは、order と同じ照合で適用して次の質問に進むこと', () async {
        final turn = await respond(
          const OrderInterpretation(
            proposal: OrderPatchProposal(productQuery: 'カフェラテ'),
            intent: OrderIntent.addItem,
          ),
        );

        expect(turn.draft.productId, 12);
        expect(turn.undoAction, UndoAction.push);
        expect(turn.reply, contains('内容を更新しました（商品：カフェラテ）'));
        expect(turn.reply, contains('ホットとアイスのどちらにしますか？'));
        expect(turn.askTarget, EditTarget.temperature);
      });

      test('商品が無く商品名が曖昧なときは選び直しを求め、見つからないときはその旨を伝えること', () async {
        final ambiguous = await respond(
          const OrderInterpretation(
            proposal: OrderPatchProposal(productQuery: 'ラテ'),
            intent: OrderIntent.addItem,
          ),
        );
        final missing = await respond(
          const OrderInterpretation(
            proposal: OrderPatchProposal(productQuery: 'ピザ'),
            intent: OrderIntent.addItem,
          ),
        );

        expect(ambiguous.needsClarification, isTrue);
        expect(ambiguous.choices, ['カフェラテ', '抹茶ラテ']);
        expect(ambiguous.undoAction, UndoAction.none);
        expect(missing.reply, contains('「ピザ」はメニューに見つかりませんでした。'));
        expect(missing.draft.productId, isNull);
        expect(missing.undoAction, UndoAction.none);
      });
    });

    group('other', () {
      test('検証を通ったモデルの返答を先頭に出し、注文の続きを聞くこと', () async {
        final turn = await respond(
          const OrderInterpretation(intent: OrderIntent.other, reply: 'こんにちは。ご注文はお決まりですか？'),
        );

        expect(turn.reply.split('\n'), ['こんにちは。ご注文はお決まりですか？', 'ご注文の商品を教えてください。（例：アイスのカフェラテをトールで）']);
        expect(turn.askTarget, EditTarget.product);
        expect(turn.undoAction, UndoAction.none);
      });

      test('検証を通らない返答は捨て、次の質問だけを出すこと', () async {
        final turn = await respond(
          const OrderInterpretation(intent: OrderIntent.other, reply: 'とてもお得な500円です'),
        );

        expect(turn.reply, 'ご注文の商品を教えてください。（例：アイスのカフェラテをトールで）');
      });

      test('返答が無くても次の質問を出すこと', () async {
        final turn = await respond(const OrderInterpretation(intent: OrderIntent.other));

        expect(turn.reply, contains('ご注文の商品を教えてください'));
      });

      test('reply があっても、intent が other でなければ出さないこと', () async {
        final turn = await respond(
          const OrderInterpretation(intent: OrderIntent.proceed, reply: 'こんにちは'),
        );

        expect(turn.reply, isNot(contains('こんにちは')));
      });
    });
  });
}
