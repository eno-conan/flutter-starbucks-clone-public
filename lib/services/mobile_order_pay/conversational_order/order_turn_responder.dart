import '../../../core/models/conversational_order.dart';
import 'order_draft_resolver.dart';

/// 取り消し用の下書き履歴に対する操作
enum UndoAction {
  /// 何もしない
  none,

  /// 変更前の下書きを積む（注文内容が変わったとき）
  push,

  /// 最後に積んだ下書きを取り出す（取り消したとき）
  pop,
}

/// 1回の発話に対するアプリの応答
///
/// 返信の文面・下書き・選択肢の種類までを決める。
/// 選択肢の実体（距離つきの店舗など）は、画面状態を持つ Provider が作る。
class OrderTurn {
  const OrderTurn({
    required this.draft,
    required this.reply,
    this.choices = const [],
    this.ambiguousStores = const [],
    this.nearestStoreRequested = false,
    this.needsClarification = false,
    this.askTarget,
    this.productChips = const [],
    this.storeChips = const [],
    this.showProductPicker = false,
    this.showStorePicker = false,
    this.undoAction = UndoAction.none,
  });

  /// 応答後の下書き
  final OrderDraft draft;

  /// 画面に出す返信
  final String reply;

  /// 曖昧な指定を選び直してもらう候補（[needsClarification] のときだけ使う）
  final List<String> choices;

  /// 店舗名が曖昧で一致した、すべての店舗（[needsClarification] のときだけ使う）
  ///
  /// 距離つきのチップへの変換（近い順・件数の絞り込み）は、現在地を知る Provider が行う。
  /// 店舗の聞き返しでは [choices] は空になる。
  final List<CatalogStore> ambiguousStores;

  /// 店舗の指定が場所の目安を表す一般語で、現在地から近い順の店舗を選択肢にするか
  /// （[needsClarification] のときだけ使う。このとき [ambiguousStores] は空）
  ///
  /// 近い順の店舗への変換（件数の絞り込み・距離の付与）は、現在地を知る Provider が行う。
  final bool nearestStoreRequested;

  /// 指定が曖昧で、[choices]、[ambiguousStores] または近い順の店舗から選び直してもらう必要があるか
  final bool needsClarification;

  /// 次の質問に答えるための選択肢を出す項目（次に聞くことが無ければ null）
  final EditTarget? askTarget;

  /// 質問への回答として出す商品名の選択肢
  final List<String> productChips;

  /// 質問への回答として出す店舗の選択肢
  final List<CatalogStore> storeChips;

  /// 「ほかの商品を選ぶ」を出すか
  final bool showProductPicker;

  /// 「ほかの店舗を選ぶ」を出すか
  final bool showStorePicker;

  /// 取り消し用の下書き履歴への操作
  final UndoAction undoAction;
}

/// 解釈結果（intent）に応じて、下書きの更新とアプリの返信を決める
///
/// 画面に出すモデルの文章は intent=other の reply だけ。照合結果・変更内容・
/// 次に聞く項目・選択肢・取り消した内容・ボタンへの案内・価格への返答は、ここで決定的に作る。
/// 画面状態や Riverpod には依存しない（商品詳細の取得は resolver 経由）。
class OrderTurnResponder {
  const OrderTurnResponder({required this.resolver});

  /// 質問への回答として出す商品・店舗の選択肢の最大件数
  static const int maxAnswerChips = 8;

  /// 数量の選択肢の上限（1〜この値）
  static const int maxQuantityChoice = 4;

  final OrderDraftResolver resolver;

  /// [interpretation] に応じた応答を作る
  ///
  /// [undoTarget] は取り消したときに戻す下書き（無ければ取り消せない）。
  /// [nearestStoresAvailable] は、現在地から近い順に提案できる店舗があるか
  /// （店舗の指定が「駅前」などの一般語のときに、近い店舗を提案するかの判断に使う）。
  Future<OrderTurn> respond({
    required OrderInterpretation interpretation,
    required OrderDraft draft,
    required OrderCatalog catalog,
    OrderDraft? undoTarget,
    bool nearestStoresAvailable = false,
  }) async {
    switch (interpretation.intent) {
      case OrderIntent.order:
        return _order(interpretation, draft, catalog, nearestStoresAvailable);
      case OrderIntent.editField:
        return _editField(interpretation, draft);
      case OrderIntent.undo:
        return _undo(draft, undoTarget);
      case OrderIntent.question:
        return _question(interpretation, draft, catalog);
      case OrderIntent.proceed:
        return _proceed(draft);
      case OrderIntent.addItem:
        return _addItem(interpretation, draft, catalog, nearestStoresAvailable);
      case OrderIntent.other:
        return _other(interpretation, draft);
    }
  }

  // 変更案をカタログと照合して下書きへ適用する
  Future<OrderTurn> _order(
    OrderInterpretation interpretation,
    OrderDraft draft,
    OrderCatalog catalog,
    bool nearestStoresAvailable,
  ) async {
    final result = await resolver.apply(
      draft: draft,
      proposal: interpretation.proposal,
      catalog: catalog,
      nearestStoresAvailable: nearestStoresAvailable,
    );
    return OrderTurn(
      draft: result.draft,
      reply: result.reply,
      choices: result.choices,
      ambiguousStores: result.ambiguousStores,
      nearestStoreRequested: result.nearestStoreRequested,
      needsClarification: result.needsClarification,
      askTarget: result.needsClarification ? null : _orderAskTarget(result),
      undoAction: OrderDraftResolver.isChanged(draft, result.draft)
          ? UndoAction.push
          : UndoAction.none,
    );
  }

  // 注文の適用後に選択肢を出す項目
  //
  // 指定されたサイズが商品に無かったときは、次に聞く項目が別でも、案内（「〜からお選びください」）に
  // 合わせてサイズの選択肢を出す。そうでなければ次に聞く項目。
  EditTarget? _orderAskTarget(DraftUpdateResult result) {
    return result.needsSizeChoice ? EditTarget.size : _askTarget(result.draft);
  }

  // 項目だけ変えたい：下書きは変えず、その項目の選択肢を出す
  OrderTurn _editField(OrderInterpretation interpretation, OrderDraft draft) {
    final target = interpretation.targetField;
    if (target == null) {
      return _other(interpretation, draft);
    }
    // 温度・サイズは商品ごとに選べる値が違うため、商品が決まっていなければ先に商品を聞く
    final needsProduct =
        (target == EditTarget.temperature || target == EditTarget.size) && draft.product == null;
    if (needsProduct) {
      return OrderTurn(
        draft: draft,
        reply: '${target.label}を変更するには、先に商品を選んでください。',
        askTarget: EditTarget.product,
      );
    }
    return OrderTurn(draft: draft, reply: 'どの${target.label}に変更しますか？', askTarget: target);
  }

  // 直前の変更を1手戻し、戻した内容を伝える
  OrderTurn _undo(OrderDraft draft, OrderDraft? undoTarget) {
    if (undoTarget == null) {
      return _withNextQuestion(draft, const ['取り消せる変更はありません。']);
    }
    final changes = OrderDraftResolver.describeChanges(draft, undoTarget);
    final lead = changes.isEmpty ? '直前の変更を取り消しました。' : '直前の変更を取り消しました（${changes.join('、')}）';
    return _withNextQuestion(undoTarget, [lead], undoAction: UndoAction.pop);
  }

  // 質問：下書きは変えず、話題ごとに決まった答えを返す
  OrderTurn _question(OrderInterpretation interpretation, OrderDraft draft, OrderCatalog catalog) {
    switch (interpretation.questionTopic ?? QuestionTopic.other) {
      case QuestionTopic.menu:
        return _menuAnswer(interpretation, draft, catalog);
      case QuestionTopic.store:
        return _storeAnswer(interpretation, draft, catalog);
      case QuestionTopic.price:
        return _withNextQuestion(draft, const ['価格は注文確認画面で表示されます。']);
      case QuestionTopic.other:
        return _withNextQuestion(draft, const ['その内容にはお答えできません。']);
    }
  }

  // メニューの質問：カテゴリ・商品名で照合した商品を選択肢にする
  OrderTurn _menuAnswer(
    OrderInterpretation interpretation,
    OrderDraft draft,
    OrderCatalog catalog,
  ) {
    final query = interpretation.categoryQuery ?? interpretation.proposal.productQuery;
    if (query == null) {
      return OrderTurn(draft: draft, reply: 'メニューは「ほかの商品を選ぶ」から一覧で選べます。', showProductPicker: true);
    }

    // 同じ名前の商品は1つにまとめる
    final matched = _matchMenu(query, catalog.products);
    final names = <String>{for (final product in matched) product.name};
    if (names.isEmpty) {
      return OrderTurn(
        draft: draft,
        reply: '「$query」に当てはまる商品は見つかりませんでした。',
        showProductPicker: true,
      );
    }
    final shown = names.take(maxAnswerChips).toList();
    final suffix = names.length > shown.length ? '主なものを表示します。' : '選ぶとご注文に進めます。';
    return OrderTurn(
      draft: draft,
      reply: '「$query」に当てはまる商品は${names.length}件あります。$suffix',
      productChips: shown,
      showProductPicker: true,
    );
  }

  // 商品カテゴリを優先し、なければ商品名で照合する
  List<CatalogProduct> _matchMenu(String query, List<CatalogProduct> products) {
    final byCategory = products.where((product) {
      final category = product.category;
      return category.isNotEmpty && (category.contains(query) || query.contains(category));
    }).toList();
    if (byCategory.isNotEmpty) {
      return byCategory;
    }
    return products.where((product) => product.name.contains(query)).toList();
  }

  // 店舗の質問：照合した店舗を選択肢にする（距離は Provider が添える）
  OrderTurn _storeAnswer(
    OrderInterpretation interpretation,
    OrderDraft draft,
    OrderCatalog catalog,
  ) {
    final query = interpretation.proposal.storeQuery;
    if (query == null) {
      return OrderTurn(draft: draft, reply: 'ご希望の店舗を選んでください。', askTarget: EditTarget.store);
    }

    final matches = OrderDraftResolver.matchStores(query, catalog.stores);
    if (matches.isEmpty) {
      return OrderTurn(draft: draft, reply: '「$query」に当てはまる店舗は見つかりませんでした。', showStorePicker: true);
    }
    final shown = matches.take(maxAnswerChips).toList();
    final suffix = matches.length > shown.length ? '主なものを表示します。' : '選ぶとご注文に進めます。';
    return OrderTurn(
      draft: draft,
      reply: '「$query」に当てはまる店舗は${matches.length}件あります。$suffix',
      storeChips: shown,
      showStorePicker: true,
    );
  }

  // 注文確認へ進みたい：反映はボタンの操作だけ。足りない項目があれば伝える
  OrderTurn _proceed(OrderDraft draft) {
    if (draft.isReady) {
      return OrderTurn(draft: draft, reply: '下のボタンから注文確認へ進めます。');
    }
    final labels = [
      for (final field in draft.missingFields) EditTarget.fromDraftField(field).label,
    ];
    return _withNextQuestion(draft, ['注文確認へ進むには、${labels.join('・')}の指定が必要です。']);
  }

  // 別の商品を追加で頼みたい
  //
  // 1回の注文で選べる商品は1つ。今の下書きに商品があるときは下書きを変えず、
  // 反映すると続けて別の商品を追加できることを案内する（商品名が付いていても差し替えない）。
  // 商品が無いとき（反映後の新しい下書き・やり直し直後）は、商品名があれば order と同じ照合で適用し、
  // 無ければ商品の選択肢を出す。モデルの reply は使わない。
  Future<OrderTurn> _addItem(
    OrderInterpretation interpretation,
    OrderDraft draft,
    OrderCatalog catalog,
    bool nearestStoresAvailable,
  ) async {
    if (draft.productId != null) {
      const lead = '1回の注文で選べる商品は1つです。この内容を注文確認に反映すると、続けて別の商品を追加できます。';
      if (draft.isReady) {
        return OrderTurn(draft: draft, reply: '$lead\n下のボタンから注文確認へ進めます。');
      }
      return _withNextQuestion(draft, const [lead]);
    }

    if (interpretation.proposal.productQuery != null) {
      return _order(interpretation, draft, catalog, nearestStoresAvailable);
    }
    return OrderTurn(draft: draft, reply: '追加する商品を教えてください。', askTarget: EditTarget.product);
  }

  // 雑談・範囲外：検証を通ったモデルの返答だけを出し、注文の続きを聞く
  OrderTurn _other(OrderInterpretation interpretation, OrderDraft draft) {
    final reply = OrderInterpretation.sanitizeReply(interpretation.reply);
    return _withNextQuestion(draft, [?reply]);
  }

  // 先頭の文に続けて、次の質問とその選択肢の対象を付ける
  OrderTurn _withNextQuestion(
    OrderDraft draft,
    List<String> lead, {
    UndoAction undoAction = UndoAction.none,
  }) {
    final question = OrderDraftResolver.nextQuestion(draft);
    return OrderTurn(
      draft: draft,
      reply: [...lead, question.text].join('\n'),
      askTarget: _askTarget(draft),
      undoAction: undoAction,
    );
  }

  EditTarget? _askTarget(OrderDraft draft) {
    final field = OrderDraftResolver.askField(draft);
    return field == null ? null : EditTarget.fromDraftField(field);
  }
}
