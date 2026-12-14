import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../../constants/order_type.dart';
import '../../../core/models/conversational_order.dart';
import '../../../core/services/logger_service.dart';
import 'order_assistant_gateway.dart';
import 'stub_order_assistant_gateway.dart';

/// 発話解釈サーバーの呼び出しに失敗したことを表す
class OrderAssistantException implements Exception {
  const OrderAssistantException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'OrderAssistantException($statusCode): $message';
}

/// 発話解釈サーバーを呼び出す実装
///
/// 接続先は Supabase Edge Function（supabase_schema/supabase/functions/orderAssistant）。
/// Genkit のフロー呼び出し形式（POST `{"data": 入力}` → `{"result": 出力}`）で通信する。
/// 認証には Supabase のアクセストークンを使い、サーバー側で利用者を検証する。
/// 返ってきた変更案はアプリ側の OrderDraftResolver でカタログと再照合する。
class RemoteOrderAssistantGateway implements OrderAssistantGateway {
  RemoteOrderAssistantGateway({
    required this.baseUrl,
    required this.accessToken,
    http.Client? client,
    this.timeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  /// サーバーのベースURL（例: https://order-assistant.example.com）
  final String baseUrl;

  /// 現在のアクセストークンを返す（未ログインなら null）
  final String? Function() accessToken;
  final Duration timeout;
  final http.Client _client;

  @override
  Future<OrderInterpretation> interpret({
    required String text,
    required OrderAssistantContext context,
  }) async {
    final token = accessToken();
    if (token == null) {
      throw const OrderAssistantException('ユーザーが認証されていません');
    }

    final response = await _client
        .post(
          Uri.parse('$baseUrl/orderAssistant'),
          headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'},
          body: jsonEncode({
            'data': {
              'text': text,
              'draft': draftSummary(context.draft),
              'productNames': context.productNames,
              'storeNames': context.storeNames,
              'history': [
                for (final message in context.history)
                  {'role': message.role.name, 'text': message.text},
              ],
              'categoryNames': context.categoryNames,
            },
          }),
        )
        .timeout(timeout);

    if (response.statusCode != 200) {
      throw OrderAssistantException('発話解釈サーバーがエラーを返しました', statusCode: response.statusCode);
    }

    final body = jsonDecode(utf8.decode(response.bodyBytes));
    final result = body is Map<String, dynamic> ? body['result'] : null;
    if (result is! Map<String, dynamic>) {
      throw const OrderAssistantException('発話解釈サーバーの応答形式が不正です');
    }
    // 商品名だけの発話の補正は、ほかの補完の後に適用する（補正後の注文に、ほかの補完を重ねないため）。
    // メニューの質問のカテゴリの検証は、その補正で作られた質問も対象にするため最後に適用する
    return correctMenuQuestion(
      complementBareProductName(
        complementFields(
          complementStoreQuery(
            parseInterpretation(result),
            text: text,
            storeNames: context.storeNames,
            productNames: context.productNames,
          ),
          text: text,
          productNames: context.productNames,
        ),
        text: text,
        productNames: context.productNames,
        categoryNames: context.categoryNames,
      ),
      text: text,
      productNames: context.productNames,
    );
  }

  /// 数量の下限・上限（範囲外は補わず、resolver が案内する）
  static const int _minQuantity = 1;
  static const int _maxQuantity = 10;

  // 数量を表す語（「2つ」「3個」「ひとつ」「二つ」など）
  static const String _quantityToken =
      r'(?:\d+\s*(?:つ|個|杯|こ|コ)|ひとつ|一つ|ふたつ|二つ|みっつ|三つ|よっつ|四つ|いつつ|五つ)';

  // 数量ではない表現: 序数・参照（「二つ目」「2つ前」）、増分（「もう一つ」）
  static final RegExp _nonQuantityExpression = RegExp(
    '(?:$_quantityToken\\s*(?:目|め|前)|もう\\s*$_quantityToken)',
  );

  /// モデルが取りこぼした項目（温度・サイズ・数量・利用方法）を、発話から決定的に補う
  ///
  /// 「駅前で、2つ。やっぱりホット」のように、モデルが一部の項目だけを返すことがあるための安全網。
  /// 補うのは次の条件を満たすときだけで、補った項目以外は変えない。
  /// - 意図が [OrderIntent.order] である。
  /// - モデルが値を返していない（モデルの値は上書きしない。ただし下記の相対サイズを除く）。
  /// - 発話から商品名を取り除いた文字列で、一意に読み取れる。
  ///   - 数量: 序数・参照（「二つ目」「1つ前」）や「もう一つ」は数量にしない。1〜10 以外は補わない。
  ///   - 温度・サイズ: 否定・訂正の語（「じゃなくて」など）があるとき、
  ///     またはホット系とアイス系（サイズなら複数のサイズ）の語が両方出るときは補わない。
  ///
  /// 相対的なサイズ（「一番小さい」「最小」「一番大きい」「最大」など）は例外で、モデルが
  /// sizeName を返していても上書きする。商品ごとのサイズ一覧をモデルは知らず推測の名前を返すため、
  /// ルールを正とし、`OrderDraftResolver.smallestSize` / `largestSize` の値に置き換える
  /// （実際のサイズへの解決は resolver）。否定・訂正の語があるとき、
  /// または「小さい」「大きい」の両方が出るときは、上書きも補完もしない。
  ///
  /// 発話本文は保持もログ出力もしない。
  static OrderInterpretation complementFields(
    OrderInterpretation interpretation, {
    required String text,
    required List<String> productNames,
  }) {
    if (interpretation.intent != OrderIntent.order) {
      return interpretation;
    }
    final proposal = interpretation.proposal;

    final remainder = StubOrderAssistantGateway.removeProductName(
      StubOrderAssistantGateway.normalizeText(text),
      productNames,
    );
    final hasNegation = StubOrderAssistantGateway.hasNegation(remainder);

    final temperature =
        proposal.temperature ?? (hasNegation ? null : _singleTemperature(remainder));
    final relativeSize = hasNegation ? null : StubOrderAssistantGateway.findRelativeSize(remainder);
    final sizeName =
        relativeSize ?? proposal.sizeName ?? (hasNegation ? null : _singleSizeName(remainder));
    final quantity = proposal.quantity ?? _safeQuantity(remainder);
    final usage = proposal.usage ?? StubOrderAssistantGateway.findUsage(remainder);

    if (temperature == proposal.temperature &&
        sizeName == proposal.sizeName &&
        quantity == proposal.quantity &&
        usage == proposal.usage) {
      return interpretation;
    }
    return OrderInterpretation(
      proposal: OrderPatchProposal(
        productQuery: proposal.productQuery,
        temperature: temperature,
        sizeName: sizeName,
        quantity: quantity,
        storeQuery: proposal.storeQuery,
        usage: usage,
        unsupportedRequests: proposal.unsupportedRequests,
      ),
      intent: interpretation.intent,
      targetField: interpretation.targetField,
      questionTopic: interpretation.questionTopic,
      categoryQuery: interpretation.categoryQuery,
      reply: interpretation.reply,
    );
  }

  // ホット系とアイス系の語が両方出るときは決められないので null
  static TemperatureHint? _singleTemperature(String text) {
    final temperatures = StubOrderAssistantGateway.findTemperatures(text);
    return temperatures.length == 1 ? temperatures.first : null;
  }

  // 複数のサイズの語が出るときは決められないので null
  static String? _singleSizeName(String text) {
    final sizeNames = StubOrderAssistantGateway.findSizeNames(text);
    return sizeNames.length == 1 ? sizeNames.first : null;
  }

  // 序数・参照を除いて数量を読み取る（範囲外は null）
  static int? _safeQuantity(String text) {
    final quantity = StubOrderAssistantGateway.findQuantity(
      text.replaceAll(_nonQuantityExpression, ' '),
    );
    if (quantity == null || quantity < _minQuantity || quantity > _maxQuantity) {
      return null;
    }
    return quantity;
  }

  /// モデルが店舗の候補を返さなかったとき、発話と店舗名の一覧から補う
  ///
  /// モデルの出力に頼らず、アプリが決定的に補う（見つからなければ null のまま）。
  /// モデルが [OrderPatchProposal.storeQuery] を返したときは上書きしない。
  /// - 店舗の質問（[OrderIntent.question] で [QuestionTopic.store]）:
  ///   [StubOrderAssistantGateway.findStoreQuery]（「〇〇店」や店舗名の一部の漢字語の推測まで使う）。
  /// - 注文（[OrderIntent.order]）: 確度の高い一致だけ。発話から商品名（[productNames] の最長一致）を
  ///   取り除いた文字列に、店舗名そのもの、または末尾の「店」を除いた店舗名が含まれるときに限り、
  ///   最長一致した店舗の完全な店舗名を補う（商品名・語の一部への誤反応を避けるため推測はしない）。
  /// - それ以外の意図: 補わない。
  ///
  /// 発話本文は保持もログ出力もしない。
  static OrderInterpretation complementStoreQuery(
    OrderInterpretation interpretation, {
    required String text,
    required List<String> storeNames,
    List<String> productNames = const [],
  }) {
    if (interpretation.proposal.storeQuery != null) {
      return interpretation;
    }
    final String? storeQuery;
    if (interpretation.intent == OrderIntent.question &&
        interpretation.questionTopic == QuestionTopic.store) {
      storeQuery = StubOrderAssistantGateway.findStoreQuery(text, storeNames);
    } else if (interpretation.intent == OrderIntent.order) {
      storeQuery = StubOrderAssistantGateway.findExactStoreName(
        StubOrderAssistantGateway.removeProductName(
          StubOrderAssistantGateway.normalizeText(text),
          productNames,
        ),
        storeNames,
      );
    } else {
      storeQuery = null;
    }
    if (storeQuery == null) {
      return interpretation;
    }
    final proposal = interpretation.proposal;
    return OrderInterpretation(
      proposal: OrderPatchProposal(
        productQuery: proposal.productQuery,
        temperature: proposal.temperature,
        sizeName: proposal.sizeName,
        quantity: proposal.quantity,
        storeQuery: storeQuery,
        usage: proposal.usage,
        unsupportedRequests: proposal.unsupportedRequests,
      ),
      intent: interpretation.intent,
      targetField: interpretation.targetField,
      questionTopic: interpretation.questionTopic,
      categoryQuery: interpretation.categoryQuery,
      reply: interpretation.reply,
    );
  }

  // 発話の前後から取り除く空白・句読点
  static final RegExp _edgePunctuation = RegExp(r'^[\s、。！!？?]+|[\s、。！!？?]+$');

  // 末尾の丁寧語（助詞「を」「で」を伴う形を含む）。「ラテをお願いします」は1回で外れる
  static final RegExp _politeSuffix = RegExp(r'[をで]?(?:ください|お願いします|お願い|ちょうだい)$|[をで]$');

  // 核が商品名の一部として一致するために必要な最小文字数（1文字は誤補正しやすい）
  static const int _minPartialMatchLength = 2;

  /// 商品名だけの短い発話をモデルが [OrderIntent.other] と返したとき、決定的に補正する
  ///
  /// 「ラテ」とだけ言われた発話が雑談として扱われ、商品の聞き返しに進めない問題への安全網。
  /// 補正するのは、モデルの結果が [OrderIntent.other] で変更案が空のときだけ
  /// （order / question / addItem などを返したときは何もしない）。
  ///
  /// 発話を [StubOrderAssistantGateway.normalizeText] でそろえ、前後の空白・句読点（「、。！!？?」）と
  /// 末尾の丁寧語（「ください」「お願い」「お願いします」「を」「で」「ちょうだい」）を1つ外した残りを「核」とする。
  /// 発話全体が核だけのときに限り、次のように補正する。
  /// - 核が商品名に完全一致、または 2 文字以上でいずれかの商品名に含まれる:
  ///   [OrderIntent.order]・productQuery=核（例: 「ラテ」「モカ」「ティー」「抹茶」）。
  ///   商品名にも含まれるカテゴリ名（例: 「ティー」）は、こちらを優先する。
  /// - 核が [categoryNames] に完全一致し、商品名の一部には含まれない:
  ///   [OrderIntent.question]・[QuestionTopic.menu]・categoryQuery=核（例: 「コーヒー」）。
  ///
  /// 核以外の内容を含む発話（「ありがとうラテ」「ラテって何」「ラテはある？」）、1 文字の核、
  /// 挨拶・雑談の語は補正しない。補正したときモデルの reply は捨てる。
  /// 補正後の productQuery / categoryQuery は、商品名ではなく発話の核（大文字小文字も発話のまま）。
  ///
  /// 発話本文は保持もログ出力もしない。
  static OrderInterpretation complementBareProductName(
    OrderInterpretation interpretation, {
    required String text,
    required List<String> productNames,
    List<String> categoryNames = const [],
  }) {
    if (interpretation.intent != OrderIntent.other || !interpretation.proposal.isEmpty) {
      return interpretation;
    }

    final core = _extractCore(text);
    if (core.isEmpty) {
      return interpretation;
    }
    // 照合は正規化後の文字列で行う（返す値は発話の核そのまま）
    final key = StubOrderAssistantGateway.normalizeText(core);

    final matchesProduct = productNames.any((name) {
      final normalizedName = StubOrderAssistantGateway.normalizeText(name);
      return normalizedName == key ||
          (key.length >= _minPartialMatchLength && normalizedName.contains(key));
    });
    if (matchesProduct) {
      return OrderInterpretation(proposal: OrderPatchProposal(productQuery: core));
    }

    final matchesCategory = categoryNames.any(
      (name) => StubOrderAssistantGateway.normalizeText(name) == key,
    );
    if (matchesCategory) {
      return OrderInterpretation(
        intent: OrderIntent.question,
        questionTopic: QuestionTopic.menu,
        categoryQuery: core,
      );
    }
    return interpretation;
  }

  // 発話から前後の空白・句読点と末尾の丁寧語を1つ外した「核」を返す（空になることがある）
  //
  // 取り除く語は日本語の助詞・丁寧語・句読点だけなので、正規化（小文字化・全角数字）の前後で
  // 結果は変わらない。そのため元の表記のまま取り出す。
  static String _extractCore(String text) {
    final trimmed = text.replaceAll(_edgePunctuation, '');
    return trimmed.replaceFirst(_politeSuffix, '').replaceAll(_edgePunctuation, '');
  }

  // カテゴリ名と、発話でそのカテゴリを指す言い換え語（正規化前の表記）
  static const Map<String, List<String>> _categoryAliases = {
    'ティー': ['お茶', '紅茶', 'ティー'],
    'コーヒー': ['コーヒー', '珈琲'],
    'ラテ': ['ラテ'],
  };

  // 照合の前に取り除く空白・句読点
  static final RegExp _matchNoise = RegExp(r'[\s、。，．,.！!？?]');

  // 検索語の候補（カタカナ・漢字・英数字それぞれの連続。種類が変わるところで区切る）
  static final RegExp _searchTermRun = RegExp(r'[ァ-ヶー]+|[一-鿿々]+|[a-z0-9]+');

  // 検索語として使う最小文字数
  static const int _minSearchTermLength = 2;

  /// メニューの質問で、モデルが返したカテゴリが発話に根拠を持たないとき、商品名の検索に切り替える
  ///
  /// 「メロン系統ある？」にモデルが categoryQuery=ティー を返し、紅茶の一覧が出てしまう問題への安全網。
  /// 対象は意図が [OrderIntent.question] で話題が [QuestionTopic.menu]、かつ categoryQuery があるときだけ
  /// （それ以外は何もしない）。categoryQuery は、次のどちらかのときだけ信用する。
  /// - 発話（[StubOrderAssistantGateway.normalizeText] のあと、空白・句読点を除く）に categoryQuery が含まれる。
  /// - 言い換え（ティー ← お茶・紅茶、コーヒー ← 珈琲、など）の語が発話に含まれる。
  ///
  /// 信用できないときは categoryQuery を捨てる。そのとき productQuery が無ければ、発話から検索語を取り出して
  /// productQuery にする。検索語は、発話のカタカナ・漢字・英数字の連続（2文字以上）のうち、
  /// いずれかの商品名に部分一致するもので最長のもの（例: 「メロン系統ある？」→「メロン」）。
  /// 見つからなければ productQuery は null のまま。モデルが productQuery を返しているときは、それを保つ。
  /// カテゴリ以外のフィールドは変えない。
  ///
  /// 発話本文は保持もログ出力もしない。
  static OrderInterpretation correctMenuQuestion(
    OrderInterpretation interpretation, {
    required String text,
    required List<String> productNames,
  }) {
    final category = interpretation.categoryQuery;
    if (interpretation.intent != OrderIntent.question ||
        interpretation.questionTopic != QuestionTopic.menu ||
        category == null) {
      return interpretation;
    }

    final normalizedText = StubOrderAssistantGateway.normalizeText(text);
    if (_isCategoryGrounded(category, normalizedText.replaceAll(_matchNoise, ''))) {
      return interpretation;
    }

    final proposal = interpretation.proposal;
    return OrderInterpretation(
      proposal: OrderPatchProposal(
        productQuery: proposal.productQuery ?? _findSearchTerm(normalizedText, productNames),
        temperature: proposal.temperature,
        sizeName: proposal.sizeName,
        quantity: proposal.quantity,
        storeQuery: proposal.storeQuery,
        usage: proposal.usage,
        unsupportedRequests: proposal.unsupportedRequests,
      ),
      intent: interpretation.intent,
      targetField: interpretation.targetField,
      questionTopic: interpretation.questionTopic,
      reply: interpretation.reply,
    );
  }

  // カテゴリが発話に含まれる、または発話に言い換え語が含まれるか（発話は正規化・句読点除去済み）
  static bool _isCategoryGrounded(String category, String squashedText) {
    final key = _squash(category);
    if (key.isEmpty) {
      return false;
    }
    if (squashedText.contains(key)) {
      return true;
    }
    for (final entry in _categoryAliases.entries) {
      if (_squash(entry.key) != key) {
        continue;
      }
      if (entry.value.any((alias) => squashedText.contains(_squash(alias)))) {
        return true;
      }
    }
    return false;
  }

  static String _squash(String value) {
    return StubOrderAssistantGateway.normalizeText(value).replaceAll(_matchNoise, '');
  }

  // 発話の連続（2文字以上）のうち、いずれかの商品名に部分一致する最長のもの（無ければ null）
  static String? _findSearchTerm(String normalizedText, List<String> productNames) {
    final normalizedNames = [
      for (final name in productNames) StubOrderAssistantGateway.normalizeText(name),
    ];
    String? found;
    for (final match in _searchTermRun.allMatches(normalizedText)) {
      final term = match.group(0);
      if (term == null || term.length < _minSearchTermLength) {
        continue;
      }
      if (found != null && term.length <= found.length) {
        continue;
      }
      if (normalizedNames.any((name) => name.contains(term))) {
        found = term;
      }
    }
    return found;
  }

  /// モデルに渡す現在の下書きの要約（ID・価格は渡さない）
  static Map<String, String> draftSummary(OrderDraft draft) {
    return {
      'product': ?draft.productName,
      'temperature': ?draft.temperatureName,
      'size': ?draft.sizeName,
      'quantity': '${draft.quantity}',
      'store': ?draft.storeName,
      'usage': ?draft.usage?.label,
    };
  }

  /// サーバー応答を解釈結果に変換する（許可値以外は捨てる）
  ///
  /// `intent` が無い・未知の値の応答（旧形式の応答）は、従来どおり注文の指定として扱う。
  /// `reply` は意図が [OrderIntent.other] で、簡易検証を通ったときだけ残す。
  static OrderInterpretation parseInterpretation(Map<String, dynamic> json) {
    final intent = _byName(OrderIntent.values, json['intent']) ?? OrderIntent.order;
    return OrderInterpretation(
      proposal: parseProposal(json),
      intent: intent,
      targetField: _byName(EditTarget.values, json['targetField']),
      questionTopic: _byName(QuestionTopic.values, json['questionTopic']),
      categoryQuery: _string(json['categoryQuery']),
      reply: intent == OrderIntent.other ? OrderInterpretation.sanitizeReply(json['reply']) : null,
    );
  }

  /// サーバー応答を変更案に変換する（許可値以外は捨てる）
  static OrderPatchProposal parseProposal(Map<String, dynamic> json) {
    final quantity = json['quantity'];
    final unsupported = json['unsupportedRequests'];
    return OrderPatchProposal(
      productQuery: _string(json['productQuery']),
      temperature: _byName(TemperatureHint.values, json['temperature']),
      sizeName: _string(json['sizeName']),
      quantity: quantity is int ? quantity : null,
      storeQuery: _string(json['storeQuery']),
      usage: _byName(const [OrderType.insideStore, OrderType.toGo], json['usage']),
      unsupportedRequests: unsupported is List
          ? unsupported.whereType<String>().toList()
          : const [],
    );
  }

  static String? _string(Object? value) {
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }

  static T? _byName<T extends Enum>(List<T> values, Object? name) {
    for (final value in values) {
      if (value.name == name) {
        return value;
      }
    }
    return null;
  }
}

/// 主系が失敗したら代替系で解釈する
///
/// モデルやサーバーが停止していても会話注文を続けられるようにする（Issue #998 完了条件）。
class FallbackOrderAssistantGateway implements OrderAssistantGateway {
  const FallbackOrderAssistantGateway({required this.primary, required this.fallback});

  final OrderAssistantGateway primary;
  final OrderAssistantGateway fallback;

  @override
  Future<OrderInterpretation> interpret({
    required String text,
    required OrderAssistantContext context,
  }) async {
    try {
      return await primary.interpret(text: text, context: context);
    } catch (error) {
      // 発話本文はログに出さない
      LoggerService.warn('会話注文: 発話解釈サーバーの呼び出しに失敗したためスタブで解釈します', error);
      return fallback.interpret(text: text, context: context);
    }
  }
}
