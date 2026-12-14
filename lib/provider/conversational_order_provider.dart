import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/models/conversational_order.dart';
import '../core/models/mobile_order_history.dart';
import '../core/models/store_mobile_order.dart';
import '../core/services/logger_service.dart';
import '../services/mobile_order_pay/conversational_order/order_assistant_gateway.dart';
import '../services/mobile_order_pay/conversational_order/order_draft_resolver.dart';
import '../services/mobile_order_pay/conversational_order/order_entry_planner.dart';
import '../services/mobile_order_pay/conversational_order/order_turn_responder.dart';
import '../services/mobile_order_pay/conversational_order/ordinal_choice_resolver.dart';
import 'auth_state_provider.dart';
import 'location_state_provider.dart';
import 'mobile_order_selected_store_provider.dart';
import 'order_settlement_provider.dart';
import 'service_providers.dart';

/// 会話注文画面の状態
class ConversationalOrderState {
  const ConversationalOrderState({
    required this.messages,
    this.draft = const OrderDraft(),
    this.choices = const [],
    this.quickReplies = const [],
    this.isProcessing = false,
    this.isApplyingToCart = false,
  });

  final List<ConversationMessage> messages;
  final OrderDraft draft;

  /// 曖昧な商品の指定を選び直してもらう選択肢（タップした文言が発話として送信される）
  ///
  /// 曖昧な店舗名の聞き返しは、距離つきの [quickReplies] で出す。
  final List<String> choices;

  /// 次の質問に答えるための選択肢（タップすると変更案を直接適用する）
  final List<QuickReply> quickReplies;

  /// 発話の解釈中・カート反映中か
  final bool isProcessing;

  /// [isProcessing] のうち、カート反映中か（処理中の吹き出しの文言を切り替えるために使う）
  final bool isApplyingToCart;

  ConversationalOrderState copyWith({
    List<ConversationMessage>? messages,
    OrderDraft? draft,
    List<String>? choices,
    List<QuickReply>? quickReplies,
    bool? isProcessing,
    bool? isApplyingToCart,
  }) {
    return ConversationalOrderState(
      messages: messages ?? this.messages,
      draft: draft ?? this.draft,
      choices: choices ?? this.choices,
      quickReplies: quickReplies ?? this.quickReplies,
      isProcessing: isProcessing ?? this.isProcessing,
      isApplyingToCart: isApplyingToCart ?? this.isApplyingToCart,
    );
  }
}

/// 会話注文の進行を管理する
///
/// 発話 → 解釈（Gateway）→ 意図ごとの応答（OrderTurnResponder / OrderDraftResolver）→ 返信、の順に処理する。
/// 選択肢のタップは変更案を直接作るため、Gateway（モデル）を通さずに同じ応答処理へ進む。
/// カート反映は利用者の明示的な操作（[applyToCart]）でのみ行う。
class ConversationalOrderNotifier extends Notifier<ConversationalOrderState> {
  static const String _greeting = 'ご注文を伺います。商品・温度・サイズ・数量・店舗・利用方法を教えてください。';

  /// 取り消せる変更の最大件数
  static const int maxUndoDepth = 10;

  OrderCatalog? _catalog;

  // 取り消し用に積んだ、変更前の下書き（新しいものが末尾）
  final List<OrderDraft> _undoStack = [];

  // 初期表示の選択肢に使うデータ（取得に失敗した場合は空のまま。自由入力は使える）
  List<MobileOrderHistory> _history = const [];
  List<StoreMobileOrder> _stores = const [];
  Set<String> _favoriteStoreNumbers = const {};
  List<QuickReply> _recentReplies = const [];
  List<QuickReply> _productReplies = const [];

  // 取消・やり直し後に遅れて届いた応答を破棄するための世代番号
  int _generation = 0;
  bool _disposed = false;

  // この会話の持ち主（別の利用者がログインしたときに会話を引き継がないため）
  String? _ownerUserId;

  @override
  ConversationalOrderState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);

    // 会話は画面を離れても保持し、注文が完了したときと別の利用者に替わったときだけ破棄する
    ref.listen(orderSettlementProvider, (_, next) {
      if (next is OrderSettlementSuccess) {
        _startNewConversation();
      }
    });
    _ownerUserId = ref.read(authStateProvider).value?.id;
    ref.listen(authStateProvider.select((auth) => auth.value?.id), (_, userId) {
      // 未ログインへの変化は、認証状態の取得失敗でも起きるため会話を残す
      if (userId == null) {
        return;
      }
      final owner = _ownerUserId;
      _ownerUserId = userId;
      if (owner != null && owner != userId) {
        _startNewConversation();
      }
    });

    _loadEntryOptions();
    return _initialState();
  }

  // 次の注文のために、会話・下書き・取得済みのデータをすべて捨てて最初からにする
  //
  // 履歴は注文の完了で変わるため、初期表示の選択肢も取得し直す。
  void _startNewConversation() {
    _generation++;
    _catalog = null;
    _undoStack.clear();
    _history = const [];
    _stores = const [];
    _favoriteStoreNumbers = const {};
    _recentReplies = const [];
    _productReplies = const [];
    state = _initialState();
    _loadEntryOptions();
  }

  ConversationalOrderState _initialState() {
    return ConversationalOrderState(
      messages: const [ConversationMessage(role: ConversationRole.assistant, text: _greeting)],
      quickReplies: _recentReplies,
    );
  }

  // 履歴と店舗を取得して、初期表示に「前回と同じ」の選択肢を出す
  Future<void> _loadEntryOptions() async {
    final generation = _generation;
    try {
      final service = ref.read(conversationalOrderServiceProvider);
      final (history, candidates) = await (
        service.loadOrderHistory(),
        service.loadStoreCandidates(),
      ).wait;
      if (_isStale(generation)) {
        return;
      }
      _history = history;
      _stores = candidates.stores;
      _favoriteStoreNumbers = candidates.favoriteStoreNumbers;
      final productNames = OrderEntryPlanner.productChoices(history);
      _productReplies = [for (final name in productNames) _productReply(name)];
      _recentReplies = _entryReplies(history, productNames);
      // 利用者がすでに入力を始めている場合は、初期表示の選択肢を出さない
      if (state.messages.length == 1 && !state.isProcessing) {
        state = state.copyWith(quickReplies: _recentReplies);
      }
    } catch (error) {
      LoggerService.warn('会話注文: 初期表示用のデータ取得に失敗しました', error);
    }
  }

  QuickReply _productReply(String name) {
    return QuickReply(
      label: name,
      message: name,
      proposal: OrderPatchProposal(productQuery: name),
    );
  }

  // 初期表示の選択肢：履歴から2つまで（前回と同じ → よく注文する商品）と、一覧から選ぶ操作
  //
  // 商品の選択肢は温度・サイズを指定しないため、「前回と同じ」と同じ商品でも
  // 「同じ商品を別の温度・サイズで」という別の選択肢になる。「前回と同じ」に含まれない商品を先に出す。
  List<QuickReply> _entryReplies(List<MobileOrderHistory> history, List<String> productNames) {
    const maxHistory = OrderEntryPlanner.maxEntryHistoryChoices;
    final recent = OrderEntryPlanner.recentOrders(history).take(maxHistory).toList();
    final covered = {for (final option in recent) option.proposal.productQuery};
    final others = [
      ...productNames.where((name) => !covered.contains(name)),
      ...productNames.where(covered.contains),
    ];

    return [
      for (final option in recent)
        QuickReply(
          label: '前回と同じ：${option.label}',
          message: '前回と同じ：${option.label}',
          proposal: option.proposal,
        ),
      for (final name in others.take(maxHistory - recent.length)) _productReply(name),
      const QuickReply.pickProduct(),
      if (_stores.isNotEmpty) const QuickReply.pickStore(label: '店舗から選ぶ'),
    ];
  }

  /// 商品の一覧から選べる商品名（カタログの商品）。取得に失敗した場合は null
  Future<List<String>?> pickableProducts() async {
    try {
      final catalog = _catalog ??= await ref.read(conversationalOrderServiceProvider).loadCatalog();
      return {for (final product in catalog.products) product.name}.toList();
    } catch (error) {
      LoggerService.warn('会話注文: 商品一覧の取得に失敗しました', error);
      return null;
    }
  }

  /// 商品の一覧から選んだ商品を下書きへ適用する
  Future<bool> selectProduct(String name) => selectQuickReply(_productReply(name));

  /// 確定した発話を送信する
  ///
  /// 発話が「二つ目で」「最後の」など序数だけのときは、いま出ている選択肢から該当するものを
  /// モデルを通さずに適用する（[OrdinalChoiceResolver]）。解決できなければモデルへ進む。
  ///
  /// 処理中に例外で失敗した場合だけ false を返す（画面側が通信エラーの案内に使う）。
  Future<bool> send(String text) {
    final trimmed = text.trim();
    // 「二つ目で」など、いま出ている選択肢を順番で選ぶ発話は、モデルを通さずに決める
    final byOrdinal = _selectByOrdinal(trimmed);
    if (byOrdinal != null) {
      return byOrdinal;
    }
    return _run(
      userText: trimmed,
      interpret: (catalog, history) => ref
          .read(orderAssistantGatewayProvider)
          .interpret(
            text: trimmed,
            context: OrderAssistantContext(
              draft: state.draft,
              productNames: catalog.products.map((p) => p.name).toList(),
              storeNames: catalog.stores.map((s) => s.storeName).toList(),
              history: history,
              categoryNames: _categoryNames(catalog),
            ),
          ),
    );
  }

  // 発話が序数（「2番目」「最後の」など）だけのとき、いま画面に出ている選択肢から該当するものを適用する
  //
  // 候補の順序は画面の表示順と同じ。文字列の選択肢（[ConversationalOrderState.choices]）があれば
  // それだけを候補にし、無ければ変更案を持つ [QuickReply] だけを候補にする
  // （店舗・商品の一覧を開く操作の選択肢は数えない）。
  // 解決できないとき（序数でない・範囲外・候補なし・処理中）は null を返し、従来どおりモデルに任せる。
  Future<bool>? _selectByOrdinal(String text) {
    if (state.isProcessing) {
      return null;
    }

    final choices = state.choices;
    if (choices.isNotEmpty) {
      final index = OrdinalChoiceResolver.resolve(text, choices.length);
      if (index == null) {
        return null;
      }
      LoggerService.info('会話注文: 序数で選択肢を決めました index=$index');
      // 文字列の選択肢のタップ（その文言を発話として送る）と同じく、文言を利用者の発言として残す
      final reply = _productReply(choices[index]);
      return _applyReply(reply, userText: reply.message);
    }

    final candidates = [
      for (final reply in state.quickReplies)
        if (reply.proposal != null) reply,
    ];
    final index = OrdinalChoiceResolver.resolve(text, candidates.length);
    if (index == null) {
      return null;
    }
    LoggerService.info('会話注文: 序数で選択肢を決めました index=$index');
    // 利用者が入力した発話をそのまま残す
    return _applyReply(candidates[index], userText: text);
  }

  // モデルに渡す商品カテゴリ名（重複と空を除き、上限まで）
  List<String> _categoryNames(OrderCatalog catalog) {
    final names = <String>{
      for (final product in catalog.products)
        if (product.category.isNotEmpty) product.category,
    };
    return names.take(OrderAssistantContext.maxCategoryNames).toList();
  }

  /// 選択肢のタップを処理する（Gateway を通さず、変更案を直接下書きへ適用する）
  ///
  /// 店舗の一覧を開く選択肢は画面側で扱うため、ここでは何もしない。
  Future<bool> selectQuickReply(QuickReply reply) => _applyReply(reply, userText: reply.message);

  // 選択肢の変更案を、[userText] を利用者の発言として直接適用する（Gateway を通さない）
  Future<bool> _applyReply(QuickReply reply, {required String userText}) {
    final proposal = reply.proposal;
    if (proposal == null) {
      return Future.value(true);
    }
    return _run(
      userText: userText,
      interpret: (_, _) async => OrderInterpretation(proposal: proposal),
    );
  }

  /// 店舗の一覧から選んだ店舗を下書きへ適用する
  Future<bool> selectStore(StoreMobileOrder store) {
    return selectQuickReply(
      QuickReply(
        label: store.storeName,
        message: store.storeName,
        proposal: OrderPatchProposal(storeQuery: store.storeName),
      ),
    );
  }

  /// 店舗の一覧から選べる店舗（今注文できる店舗だけ。現在地が分かれば近い順で、距離つき）
  List<StoreMobileOrder> pickableStores() {
    final service = ref.read(conversationalOrderServiceProvider);
    return _storesByDistance().where(service.canOrderAt).toList();
  }

  // 現在地が分かるときは、距離を付けて近い順に並べる（位置情報は後から取得できることもあるため毎回見る）
  List<StoreMobileOrder> _storesByDistance() {
    final position = ref.read(locationProvider).position;
    if (position == null) {
      return _stores;
    }
    return OrderEntryPlanner.sortedByDistance(
      _stores,
      latitude: position.latitude,
      longitude: position.longitude,
    );
  }

  // 発話または選択肢を、解釈 → 意図ごとの応答（カタログ照合を含む）→ 返信の順に処理する
  //
  // [interpret] には、カタログと、モデルに渡す会話履歴（今回の発話を含まない）が渡される。
  Future<bool> _run({
    required String userText,
    required Future<OrderInterpretation> Function(
      OrderCatalog catalog,
      List<ConversationMessage> history,
    )
    interpret,
  }) async {
    if (userText.isEmpty || state.isProcessing) {
      return true;
    }

    final generation = _generation;
    final draftBefore = state.draft;
    final undoTarget = _undoStack.isEmpty ? null : _undoStack.last;
    final previousChoices = state.choices;
    final previousQuickReplies = state.quickReplies;
    // 発話の直前に画面へ出ていた選択肢（タップで答えられるもの）のラベル
    final history = OrderAssistantContext.buildHistory(
      state.messages,
      lastChoiceLabels: [
        ...previousChoices,
        for (final reply in previousQuickReplies)
          if (reply.proposal != null) reply.label,
      ],
    );
    state = state.copyWith(
      messages: [
        ...state.messages,
        ConversationMessage(role: ConversationRole.user, text: userText),
      ],
      choices: const [],
      quickReplies: const [],
      isProcessing: true,
    );

    try {
      final service = ref.read(conversationalOrderServiceProvider);
      final catalog = _catalog ??= await service.loadCatalog();
      final interpretation = await interpret(catalog, history);
      // 発話・履歴・返信の本文はログに出さない（意図の種類だけ）
      LoggerService.info('会話注文: 発話を解釈しました intent=${interpretation.intent.name}');
      final resolver = OrderDraftResolver(loadProductDetail: service.loadProductDetail);
      final responder = OrderTurnResponder(resolver: resolver);
      // 店舗の指定が「駅前」などの一般語のときだけ、現在地から近い順の店舗を用意する
      final storeQuery = interpretation.proposal.storeQuery;
      var nearestStores = const <StoreMobileOrder>[];
      if (storeQuery != null && OrderDraftResolver.isGenericStoreQuery(storeQuery)) {
        nearestStores = _nearestOrderableStores();
      }
      final turn = await responder.respond(
        interpretation: interpretation,
        draft: draftBefore,
        catalog: catalog,
        undoTarget: undoTarget,
        nearestStoresAvailable: nearestStores.isNotEmpty,
      );

      if (_isStale(generation)) {
        return true;
      }
      _updateUndoStack(turn.undoAction, draftBefore);
      state = state.copyWith(
        messages: [
          ...state.messages,
          ConversationMessage(role: ConversationRole.assistant, text: turn.reply),
        ],
        draft: turn.draft,
        choices: turn.needsClarification ? turn.choices : const [],
        quickReplies: _quickRepliesFor(turn, nearestStores),
        isProcessing: false,
      );
      return true;
    } catch (error) {
      LoggerService.warn('会話注文: 発話の処理に失敗しました', error);
      if (_isStale(generation)) {
        return true;
      }
      state = state.copyWith(
        messages: [
          ...state.messages,
          const ConversationMessage(
            role: ConversationRole.assistant,
            text: '処理に失敗しました。もう一度入力するか、通常の商品選択からご注文ください。',
          ),
        ],
        // 選び直せるように、直前の選択肢を戻す
        choices: previousChoices,
        quickReplies: previousQuickReplies,
        isProcessing: false,
      );
      return false;
    }
  }

  // 取り消し用の下書き履歴を更新する（上限を超えたら古いものから捨てる）
  void _updateUndoStack(UndoAction action, OrderDraft draftBefore) {
    switch (action) {
      case UndoAction.none:
        return;
      case UndoAction.push:
        _undoStack.add(draftBefore);
        if (_undoStack.length > maxUndoDepth) {
          _undoStack.removeAt(0);
        }
      case UndoAction.pop:
        if (_undoStack.isNotEmpty) {
          _undoStack.removeLast();
        }
    }
  }

  // 応答に添える選択肢を作る
  //
  // 質問への回答（商品・店舗）が先、次の質問に答えるための選択肢が後。
  // 店舗名の聞き返しは、店舗のチップ（距離つき・近い順の上位だけ）で選び直してもらう。
  // 店舗の指定が「駅前」などの一般語のときは、店名の一致ではなく現在地から近い順の店舗を出す
  // （[nearestStores] は、そのときに用意した今注文できる店舗）。
  // 商品の聞き返しは、選択肢をここでは出さない（[ConversationalOrderState.choices] を使う）。
  List<QuickReply> _quickRepliesFor(OrderTurn turn, List<StoreMobileOrder> nearestStores) {
    if (turn.nearestStoreRequested) {
      return _nearestStoreReplies(nearestStores);
    }
    if (turn.ambiguousStores.isNotEmpty) {
      return _ambiguousStoreReplies(turn.ambiguousStores);
    }
    if (turn.needsClarification) {
      return const [];
    }
    final target = turn.askTarget;
    return [
      for (final name in turn.productChips) _productReply(name),
      ..._storeAnswerReplies(turn.storeChips),
      if (turn.showProductPicker) const QuickReply.pickProduct(),
      if (turn.showStorePicker) const QuickReply.pickStore(),
      if (target != null) ..._repliesFor(target, turn.draft),
    ];
  }

  // 項目に答えるための選択肢を作る
  List<QuickReply> _repliesFor(EditTarget target, OrderDraft draft) {
    switch (target) {
      case EditTarget.product:
        return [..._productReplies, const QuickReply.pickProduct()];
      case EditTarget.temperature:
        return _temperatureReplies(draft);
      case EditTarget.size:
        return [
          for (final name in draft.product?.sizeList ?? const <String>[])
            QuickReply(
              label: name,
              message: name,
              proposal: OrderPatchProposal(sizeName: name),
            ),
        ];
      case EditTarget.quantity:
        return [
          for (var count = 1; count <= OrderTurnResponder.maxQuantityChoice; count++)
            QuickReply(
              label: '$count個',
              message: '$count個',
              proposal: OrderPatchProposal(quantity: count),
            ),
        ];
      case EditTarget.store:
        return _storeReplies();
      case EditTarget.usage:
        return [
          for (final usage in OrderEntryPlanner.usageChoices(_history))
            QuickReply(
              label: OrderDraftResolver.usageLabel(usage),
              message: OrderDraftResolver.usageLabel(usage),
              proposal: OrderPatchProposal(usage: usage),
            ),
        ];
    }
  }

  // 店舗の質問への回答：照合した店舗を、分かれば現在地からの距離つきで選択肢にする
  List<QuickReply> _storeAnswerReplies(List<CatalogStore> matches) {
    if (matches.isEmpty) {
      return const [];
    }
    final byNumber = {for (final store in _storesByDistance()) store.storeNumber: store};
    return [for (final match in matches) _storeAnswerReply(match, byNumber[match.storeNumber])];
  }

  // 店舗名の聞き返し：一致した店舗を、現在地が分かれば近い順に、上位の数件だけ距離つきで選択肢にする
  //
  // 現在地が分からないときは一致した順のまま。上限より多く一致したときだけ、
  // 残りを選ぶための店舗の一覧を開く操作を末尾に付ける。
  List<QuickReply> _ambiguousStoreReplies(List<CatalogStore> matches) {
    const maxChoices = OrderEntryPlanner.maxAmbiguousStoreChoices;
    final ordered = _storesByDistance();
    final byNumber = {for (final store in ordered) store.storeNumber: store};

    var sorted = matches;
    if (ref.read(locationProvider).position != null) {
      // ordered は近い順（座標が不明な店舗は最後）。一覧に無い店舗は、さらにその後ろに置く
      final matchedByNumber = {for (final match in matches) match.storeNumber: match};
      sorted = [
        for (final store in ordered) ?matchedByNumber[store.storeNumber],
        ...matches.where((match) => !byNumber.containsKey(match.storeNumber)),
      ];
    }

    return [
      for (final match in sorted.take(maxChoices))
        _storeAnswerReply(match, byNumber[match.storeNumber]),
      if (sorted.length > maxChoices) const QuickReply.pickStore(),
    ];
  }

  // 現在地から近い順に提案できる、今注文できる店舗
  //
  // 現在地が分からないとき、または店舗の座標が全店舗で分からないときは空（従来の名前の一致に任せる）。
  // 座標が不明な店舗は距離が付かないため最後に並び、提案の上位には出さない。
  List<StoreMobileOrder> _nearestOrderableStores() {
    if (ref.read(locationProvider).position == null) {
      return const [];
    }
    final orderable = pickableStores();
    return orderable.any(_hasCoordinates) ? orderable : const [];
  }

  bool _hasCoordinates(StoreMobileOrder store) {
    return store.latitude != null && store.longitude != null;
  }

  // 場所の目安を表す一般語の聞き返し：全店舗から近い順の上位数件を、距離つきの選択肢にする
  //
  // 座標が不明な店舗は出さない。上限より多く注文できる店舗があるときだけ、
  // 残りを選ぶための店舗の一覧を開く操作を末尾に付ける。
  List<QuickReply> _nearestStoreReplies(List<StoreMobileOrder> orderable) {
    final shown = orderable
        .where(_hasCoordinates)
        .take(OrderEntryPlanner.maxAmbiguousStoreChoices)
        .toList();
    return [
      for (final store in shown)
        _storeAnswerReply(
          CatalogStore(storeNumber: store.storeNumber, storeName: store.storeName),
          store,
        ),
      if (orderable.length > shown.length) const QuickReply.pickStore(),
    ];
  }

  // 照合した店舗を答えとして選ぶ選択肢（分かれば現在地からの距離を添える）
  QuickReply _storeAnswerReply(CatalogStore match, StoreMobileOrder? store) {
    final distance = OrderEntryPlanner.formatDistance(store?.distance);
    return QuickReply(
      label: distance == null ? match.storeName : '${match.storeName}（$distance）',
      message: match.storeName,
      proposal: OrderPatchProposal(storeQuery: match.storeName),
    );
  }

  List<QuickReply> _temperatureReplies(OrderDraft draft) {
    final replies = <QuickReply>[];
    for (final typeName in draft.product?.temperatureTypeList ?? const <String>[]) {
      final hint = TemperatureHint.fromTypeName(typeName);
      if (hint != null) {
        replies.add(
          QuickReply(
            label: hint.label,
            message: hint.label,
            proposal: OrderPatchProposal(temperature: hint),
          ),
        );
      }
    }
    return replies;
  }

  // 店舗の選択肢（選択中 → 前回 → お気に入り → 近い順）と、一覧から選ぶ操作
  List<QuickReply> _storeReplies() {
    if (_stores.isEmpty) {
      return const [];
    }
    final service = ref.read(conversationalOrderServiceProvider);
    final choices = OrderEntryPlanner.storeChoices(
      stores: _storesByDistance(),
      history: _history,
      canOrder: service.canOrderAt,
      selectedStore: ref.read(selectedStoreProvider),
      favoriteStoreNumbers: _favoriteStoreNumbers,
    );
    return [
      for (final choice in choices)
        QuickReply(
          label: choice.label,
          message: choice.store.storeName,
          proposal: OrderPatchProposal(storeQuery: choice.store.storeName),
        ),
      const QuickReply.pickStore(),
    ];
  }

  /// 会話と下書きを最初からやり直す（処理中の応答は破棄する）
  void reset() {
    _generation++;
    _undoStack.clear();
    state = _initialState();
  }

  /// カート内の商品の合計点数
  Future<int> cartItemCount() {
    return ref.read(conversationalOrderServiceProvider).cartItemCount();
  }

  /// 下書きをカートへ反映する（成功時 true）
  Future<bool> applyToCart({required bool replaceExisting}) async {
    if (!state.draft.isReady || state.isProcessing) {
      return false;
    }
    final generation = _generation;
    final applied = state.draft;
    state = state.copyWith(isProcessing: true, isApplyingToCart: true);
    try {
      await ref
          .read(conversationalOrderServiceProvider)
          .applyDraftToCart(applied, replaceExisting: replaceExisting);
      // やり直し・注文完了・利用者の切替で会話が替わっていたら、新しい会話の状態は触らない
      if (!_isStale(generation)) {
        _startNextDraft(applied);
      }
      return true;
    } catch (error) {
      LoggerService.warn('会話注文: カートへの反映に失敗しました', error);
      if (!_disposed) {
        state = state.copyWith(isProcessing: false, isApplyingToCart: false);
      }
      return false;
    }
  }

  // カートへ反映した後、会話は残したまま新しい下書きから始める
  //
  // 店舗と利用方法は引き継ぐ。反映済みの変更は戻せないため、取り消し用の履歴は空にする。
  void _startNextDraft(OrderDraft applied) {
    _undoStack.clear();
    state = state.copyWith(
      messages: [
        ...state.messages,
        const ConversationMessage(
          role: ConversationRole.assistant,
          text: 'カートに反映しました。続けて別の商品を追加できます。商品を教えてください。',
        ),
      ],
      draft: OrderDraft(
        storeNumber: applied.storeNumber,
        storeName: applied.storeName,
        usage: applied.usage,
      ),
      choices: const [],
      quickReplies: _repliesFor(EditTarget.product, const OrderDraft()),
      isProcessing: false,
      isApplyingToCart: false,
    );
  }

  bool _isStale(int generation) => _disposed || generation != _generation;
}

/// 会話注文の状態を管理するProvider
///
/// 画面を離れても会話を保持する（注文確認画面から戻っても続きから再開できるように）。
/// 破棄するのは、注文が完了したとき、別の利用者に替わったとき、「やり直す」を押したとき。
final conversationalOrderProvider =
    NotifierProvider<ConversationalOrderNotifier, ConversationalOrderState>(
      ConversationalOrderNotifier.new,
    );
