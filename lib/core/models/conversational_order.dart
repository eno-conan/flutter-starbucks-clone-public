import '../../constants/order_type.dart';
import 'product_detail.dart';

/// 会話注文（Issue #998 段階1）で使うデータ契約
///
/// AI（現状はスタブ）の責務は「発話から [OrderPatchProposal] を作る」まで。
/// 商品ID・価格・店舗の確定は [OrderDraft] を更新する通常のプログラムで行う。

/// チャットの発言者
enum ConversationRole { user, assistant }

/// チャットの1発言
class ConversationMessage {
  const ConversationMessage({required this.role, required this.text});

  final ConversationRole role;
  final String text;
}

/// 温度の指定（カタログの temperature_types.type_name に対応）
enum TemperatureHint {
  hot('HOT', 'ホット'),
  ice('ICE', 'アイス');

  const TemperatureHint(this.typeName, this.label);

  /// temperature_types.type_name
  final String typeName;

  /// 画面表示用の名称
  final String label;

  /// カタログの type_name から対応する指定を返す
  static TemperatureHint? fromTypeName(String typeName) {
    for (final hint in TemperatureHint.values) {
      if (hint.typeName == typeName.toUpperCase()) {
        return hint;
      }
    }
    return null;
  }
}

/// 発話から作られる注文変更案
///
/// 商品・店舗は候補文字列に留め、ID・価格・確定フラグは持たせない。
/// 適用前に [OrderDraft] 側でカタログと照合する。
class OrderPatchProposal {
  const OrderPatchProposal({
    this.productQuery,
    this.temperature,
    this.sizeName,
    this.quantity,
    this.storeQuery,
    this.usage,
    this.unsupportedRequests = const [],
  });

  /// 商品名の候補（部分一致を含む）
  final String? productQuery;

  /// 温度の指定
  final TemperatureHint? temperature;

  /// サイズ名（sizes.size_name: Short / Tall / Grande / GG）
  ///
  /// Short と Small は同じサイズとして照合する。「一番小さい」「一番大きい」などの相対的な指定は、
  /// 特別な値（`OrderDraftResolver.smallestSize` / `largestSize`）で表し、商品確定後にその商品の
  /// 先頭・末尾のサイズへ解決する。
  final String? sizeName;

  /// 数量
  final int? quantity;

  /// 店舗名の候補（部分一致を含む）
  final String? storeQuery;

  /// 利用方法
  final OrderType? usage;

  /// 未対応の指定（黙って落とさず利用者に伝えるため保持する）
  final List<String> unsupportedRequests;

  /// 何も読み取れなかったか
  bool get isEmpty =>
      productQuery == null &&
      temperature == null &&
      sizeName == null &&
      quantity == null &&
      storeQuery == null &&
      usage == null &&
      unsupportedRequests.isEmpty;
}

/// 発話の意図
///
/// モデルが分類し、アプリがその分類に応じた処理と文面を決定的に作る。
/// [name] がサーバー応答の `intent` の値と一致する。
enum OrderIntent {
  /// 注文内容の指定・変更（変更案を下書きへ適用する）
  order,

  /// 項目だけを変えたい（値は未指定。その項目の選択肢を出す）
  editField,

  /// 直前の変更を取り消す
  undo,

  /// 質問（メニュー・店舗・価格など）
  question,

  /// 注文確認へ進みたい
  proceed,

  /// 今の注文とは別に、もう1つ別の商品を追加で頼みたい
  ///
  /// 商品名が言われていれば [OrderPatchProposal.productQuery] が入る。
  /// 商品のカスタマイズ（ホイップの追加など）は含まず、それは [order] の未対応指定として扱う。
  addItem,

  /// 雑談・範囲外
  other,
}

/// 質問の話題（[name] がサーバー応答の `questionTopic` の値と一致する）
enum QuestionTopic { menu, store, price, other }

/// 変更したい項目（[name] がサーバー応答の `targetField` の値と一致する）
enum EditTarget {
  product('商品'),
  temperature('温度'),
  size('サイズ'),
  quantity('数量'),
  store('店舗'),
  usage('利用方法');

  const EditTarget(this.label);

  /// 利用者向けの項目名
  final String label;

  /// 未決定の項目に対応する変更対象
  static EditTarget fromDraftField(DraftField field) {
    switch (field) {
      case DraftField.product:
        return EditTarget.product;
      case DraftField.temperature:
        return EditTarget.temperature;
      case DraftField.size:
        return EditTarget.size;
      case DraftField.store:
        return EditTarget.store;
      case DraftField.usage:
        return EditTarget.usage;
    }
  }
}

/// 発話の解釈結果（意図 + 注文変更案）
///
/// 画面に出すモデルの文章は、[intent] が [OrderIntent.other] のときの [reply] だけ。
/// 事実に関わる文（照合結果・変更内容・次の質問など）はアプリが決定的に作る。
class OrderInterpretation {
  const OrderInterpretation({
    this.proposal = const OrderPatchProposal(),
    this.intent = OrderIntent.order,
    this.targetField,
    this.questionTopic,
    this.categoryQuery,
    this.reply,
  });

  /// [reply] の最大文字数
  static const int maxReplyLength = 80;

  // 価格に触れる語（数字＋円、¥、税込・税抜、無料、割引）
  static final RegExp _priceWords = RegExp(r'[0-9０-９]\s*円|[¥￥]|税込|税抜|無料|割引|値引');

  // 完了・確定をうたう語
  static final RegExp _completionWords = RegExp(
    r'確定し|注文し(?:ました|た)|注文完了|カートに(?:入れ|追加)|決済|承りました|完了しました',
  );

  /// 変更案（意図が [OrderIntent.order] のときに下書きへ適用する）
  final OrderPatchProposal proposal;
  final OrderIntent intent;

  /// [OrderIntent.editField] で変えたい項目
  final EditTarget? targetField;

  /// [OrderIntent.question] の話題
  final QuestionTopic? questionTopic;

  /// 質問で指定された商品カテゴリ（例: ティー）
  final String? categoryQuery;

  /// [OrderIntent.other] のときだけ画面に出せる、モデルの短い返答
  ///
  /// [sanitizeReply] を通った文だけを持たせる。
  final String? reply;

  /// モデルの返答を画面に出してよいか簡易検証する（出せないときは null）
  ///
  /// 80字以内・改行は1つまで・価格に触れない・完了や確定をうたわない、を満たす文だけを返す。
  /// サーバー側でも同じ規則で検証しているが、旧サーバーや別実装に備えてアプリ側でも確認する。
  static String? sanitizeReply(Object? value) {
    if (value is! String) {
      return null;
    }
    final text = value.trim();
    if (text.isEmpty || text.length > maxReplyLength) {
      return null;
    }
    if ('\n'.allMatches(text).length > 1) {
      return null;
    }
    if (_priceWords.hasMatch(text) || _completionWords.hasMatch(text)) {
      return null;
    }
    return text;
  }
}

/// 選択肢をタップしたときの動作
enum QuickReplyKind {
  /// 変更案を下書きへ直接適用する
  apply,

  /// 店舗の一覧から選ぶ操作を開く
  pickStore,

  /// 商品の一覧から選ぶ操作を開く
  pickProduct,
}

/// タップで答えられる選択肢（モデルを通さず、変更案を直接下書きに適用する）
///
/// [kind] が [QuickReplyKind.apply] 以外の選択肢は、一覧から選ぶ操作を開く（[proposal] は null）。
class QuickReply {
  const QuickReply({required this.label, required this.message, required this.proposal})
    : kind = QuickReplyKind.apply;

  /// 店舗の一覧から選ぶ操作を開く選択肢
  const QuickReply.pickStore({this.label = 'ほかの店舗を選ぶ'})
    : message = '',
      proposal = null,
      kind = QuickReplyKind.pickStore;

  /// 商品の一覧から選ぶ操作を開く選択肢
  const QuickReply.pickProduct()
    : label = 'ほかの商品を選ぶ',
      message = '',
      proposal = null,
      kind = QuickReplyKind.pickProduct;

  /// タップしたときの動作
  final QuickReplyKind kind;

  /// 選択肢に表示する文言
  final String label;

  /// 選んだときにチャットへ出す利用者の発言
  final String message;

  /// 下書きに適用する変更案
  final OrderPatchProposal? proposal;

  bool get opensStorePicker => kind == QuickReplyKind.pickStore;

  bool get opensProductPicker => kind == QuickReplyKind.pickProduct;
}

/// 照合に使う商品（カタログの正）
class CatalogProduct {
  const CatalogProduct({required this.id, required this.name, this.category = ''});

  final int id;
  final String name;

  /// 商品カテゴリ名（カタログの category_name。不明なら空文字）
  final String category;
}

/// 照合に使う店舗（カタログの正）
class CatalogStore {
  const CatalogStore({required this.storeNumber, required this.storeName});

  final String storeNumber;
  final String storeName;
}

/// 会話注文で参照するカタログ
class OrderCatalog {
  const OrderCatalog({required this.products, required this.stores});

  final List<CatalogProduct> products;
  final List<CatalogStore> stores;
}

/// 注文に必要で、まだ決まっていない項目
enum DraftField { product, temperature, size, store, usage }

/// 会話で組み立てる注文の下書き（初期対応は1商品）
///
/// ID・価格はすべてカタログ照合済みの値のみを保持する。
/// [temperatureHint] / [sizeHint] は商品確定前に受けた指定で、商品確定時に照合する。
/// ヒントは照合済みの値（[temperatureName] / [sizeName]）とは別に、商品が決まるまで
/// 「受付済み」として表示する（[pendingTemperature] / [pendingSize]）。確定値としては扱わない。
class OrderDraft {
  const OrderDraft({
    this.product,
    this.temperatureTypeId,
    this.temperatureName,
    this.sizeId,
    this.sizeName,
    this.unitPrice,
    this.quantity = 1,
    this.storeNumber,
    this.storeName,
    this.usage,
    this.temperatureHint,
    this.sizeHint,
  });

  /// カタログから取得した商品詳細（温度・サイズ・価格の照合に使う）
  final ProductDetail? product;
  final int? temperatureTypeId;
  final String? temperatureName;
  final int? sizeId;
  final String? sizeName;

  /// 選択サイズの税抜単価（カタログ値）
  final int? unitPrice;
  final int quantity;
  final String? storeNumber;
  final String? storeName;
  final OrderType? usage;
  final TemperatureHint? temperatureHint;
  final String? sizeHint;

  int? get productId => product?.id;
  String? get productName => product?.name;

  /// 商品が決まる前に受けた温度の指定（未照合。商品が決まれば [temperatureName] に反映される）
  TemperatureHint? get pendingTemperature => product == null ? temperatureHint : null;

  /// 商品が決まる前に受けたサイズの指定（未照合。商品が決まれば [sizeName] に反映される）
  String? get pendingSize => product == null ? sizeHint : null;

  /// 未決定の項目（質問する順）
  List<DraftField> get missingFields => [
    if (product == null) DraftField.product,
    if (temperatureTypeId == null) DraftField.temperature,
    if (sizeId == null) DraftField.size,
    if (storeNumber == null) DraftField.store,
    if (usage == null) DraftField.usage,
  ];

  /// 注文確認画面へ反映できる状態か
  bool get isReady => missingFields.isEmpty && unitPrice != null;

  /// 税抜小計（カタログ単価 × 数量）
  int? get subtotalWithoutTax => unitPrice == null ? null : unitPrice! * quantity;

  /// 商品を差し替える（温度・サイズ・単価は商品ごとに異なるため未選択に戻す）
  OrderDraft withProduct(ProductDetail product) {
    return OrderDraft(
      product: product,
      quantity: quantity,
      storeNumber: storeNumber,
      storeName: storeName,
      usage: usage,
      temperatureHint: temperatureHint,
      sizeHint: sizeHint,
    );
  }

  /// 指定した項目だけを更新したコピーを返す
  ///
  /// 温度・サイズのヒントは [clearTemperatureHint] / [clearSizeHint] で消せる。
  OrderDraft copyWith({
    int? temperatureTypeId,
    String? temperatureName,
    int? sizeId,
    String? sizeName,
    int? unitPrice,
    int? quantity,
    String? storeNumber,
    String? storeName,
    OrderType? usage,
    TemperatureHint? temperatureHint,
    String? sizeHint,
    bool clearTemperatureHint = false,
    bool clearSizeHint = false,
  }) {
    return OrderDraft(
      product: product,
      temperatureTypeId: temperatureTypeId ?? this.temperatureTypeId,
      temperatureName: temperatureName ?? this.temperatureName,
      sizeId: sizeId ?? this.sizeId,
      sizeName: sizeName ?? this.sizeName,
      unitPrice: unitPrice ?? this.unitPrice,
      quantity: quantity ?? this.quantity,
      storeNumber: storeNumber ?? this.storeNumber,
      storeName: storeName ?? this.storeName,
      usage: usage ?? this.usage,
      temperatureHint: clearTemperatureHint ? null : temperatureHint ?? this.temperatureHint,
      sizeHint: clearSizeHint ? null : sizeHint ?? this.sizeHint,
    );
  }
}
