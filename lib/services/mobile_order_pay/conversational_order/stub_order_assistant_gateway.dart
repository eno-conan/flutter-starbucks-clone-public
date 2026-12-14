import '../../../constants/order_type.dart';
import '../../../core/models/conversational_order.dart';
import 'order_assistant_gateway.dart';
import 'order_draft_resolver.dart';

/// ルールベースで発話を解釈するスタブ
///
/// モデル接続前に「質問 → 確認 → 注文確認画面への反映」の縦断を通すための実装。
/// キーワード一致だけで意図と変更案を作り、照合・検証は呼び出し側に任せる。
/// モデルの返答（reply）は作らない。
class StubOrderAssistantGateway implements OrderAssistantGateway {
  const StubOrderAssistantGateway();

  // 商品名に完全一致しないときの汎用語（複数候補として聞き返す）
  static const List<String> _genericProductWords = ['ラテ', 'ティー', 'コーヒー', 'ジュース'];

  // ひらがな表記（「ほっと」「あいす」など）も含む。
  // 他の語の一部に含まれて誤検知しやすい語（例: 英字の 'ice' は 'price' に含まれる）は、
  // 既存の振る舞いを変えないためそのまま残している。
  static const List<String> _hotWords = ['ホット', 'hot', 'ほっと', '温かい', 'あたたかい', 'あったかい'];
  static const List<String> _iceWords = ['アイス', 'ice', 'あいす', '冷たい', 'つめたい'];

  // キーは sizes.size_name
  static const Map<String, List<String>> _sizeWords = {
    'Short': ['ショート', 'short', 'しょーと'],
    'Tall': ['トール', 'tall', 'とーる'],
    'Grande': ['グランデ', 'grande', 'ぐらんで'],
    'GG': ['ベンティ', 'venti', 'gg', 'べんてぃ'],
  };

  // 商品ごとのサイズ一覧に対する相対的な指定（その商品の最小・最大のサイズ）
  static const List<String> _smallestSizeWords = [
    '一番小さい',
    'いちばん小さい',
    '最小',
    '小さいの',
    '小さい方',
    '小さいほう',
  ];
  static const List<String> _largestSizeWords = ['一番大きい', 'いちばん大きい', '最大', '大きいの', '大きい方', '大きいほう'];

  // 否定・訂正の語（「ホットじゃなくて」など。どちらを指すか決められない）
  static final RegExp _negationWords = RegExp('じゃなく|ではなく|でなく|じゃない|ではない');

  static const List<String> _insideStoreWords = ['店内', 'イートイン'];
  static const List<String> _toGoWords = ['持ち帰り', 'もちかえり', 'テイクアウト', 'to go', 'togo'];

  // 初期段階で未対応の指定（キー: 検出語, 値: 利用者へ伝える名称）
  static const Map<String, String> _unsupportedWords = {
    'ミルク': 'ミルクの変更',
    'シロップ': 'シロップの追加・変更',
    'ホイップ': 'ホイップの追加・変更',
    'ショット': 'エスプレッソショットの追加',
    '氷': '氷の量の変更',
    'ドライブスルー': 'ドライブスルーでの受け取り',
  };

  // 直前の変更を取り消したい語
  static const List<String> _undoWords = ['間違え', '取り消', '取消', '戻して'];

  // 項目を変えたい語
  static const List<String> _editWords = ['変えたい', '変更したい', '変えて', '変更して'];

  // 変えたい項目を示す語（先に並べた項目を優先する）
  static const Map<EditTarget, List<String>> _editTargetWords = {
    EditTarget.store: ['店舗', 'お店', 'ストア'],
    EditTarget.size: ['サイズ', 'size'],
    EditTarget.product: ['商品', 'メニュー', 'ドリンク', '飲み物'],
    EditTarget.temperature: ['温度'],
    EditTarget.quantity: ['数量', '個数'],
    EditTarget.usage: ['利用方法', '受け取り方法'],
  };

  // 別の商品を追加で頼みたい語
  static const List<String> _addItemWords = [
    '追加したい',
    '追加で',
    'もう1品',
    'もう一品',
    '別の商品',
    'ほかの商品',
    '他の商品',
    '別のドリンク',
  ];

  // 商品のカスタマイズを表す語（これを含む発話は「商品の追加」ではなくカスタマイズの指定として扱う）
  static const List<String> _customizationWords = ['ホイップ', 'シロップ', 'ミルク', 'ショット', '氷'];

  // 「あとカフェラテも」のように、先頭の接続語と末尾の「も」で別の商品を足す言い方
  static final RegExp _addItemLead = RegExp(r'^\s*(?:あとは|あと|それと|ほかに)');
  static final RegExp _addItemTail = RegExp(r'も[\s。.！!、,]*$');

  // 質問らしい語
  static const List<String> _questionWords = ['?', '？', 'ある', 'あります', 'どんな'];

  // 価格を尋ねる語
  static const List<String> _priceWords = ['値段', '価格', 'いくら', '料金'];

  // 店舗を指す語
  static const List<String> _storeNouns = ['店舗', 'お店'];

  // カテゴリを指す語（キーはカテゴリ名）
  static const Map<String, List<String>> _categoryWords = {
    'ティー': ['お茶', '紅茶', 'ティー', '緑茶'],
    'コーヒー': ['コーヒー', '珈琲'],
    'ラテ': ['ラテ'],
  };

  static const Map<String, int> _wordQuantities = {
    'ひとつ': 1,
    '一つ': 1,
    'ふたつ': 2,
    '二つ': 2,
    'みっつ': 3,
    '三つ': 3,
    'よっつ': 4,
    '四つ': 4,
    'いつつ': 5,
    '五つ': 5,
  };

  static final RegExp _digitQuantity = RegExp(r'(\d+)\s*(?:つ|個|杯|こ|コ)');
  static final RegExp _storeSuffix = RegExp(r'([一-龥々ァ-ヶー]{2,})店');
  static final RegExp _kanjiRun = RegExp(r'[一-龥々]{2,}');

  // 「池袋って店舗ある？」の「池袋」
  static final RegExp _storeAskName = RegExp(r'([一-龥々ァ-ヶー]{2,}?)(?:って|は|に|の)(?:店舗|お店)');

  @override
  Future<OrderInterpretation> interpret({
    required String text,
    required OrderAssistantContext context,
  }) async {
    final normalized = normalizeText(text);
    final proposal = _buildProposal(normalized, context);

    // 注文内容の指定が1つでもあれば、取り消し・項目変更・質問の語があっても注文として扱う
    // （例: 「間違えた、グランデで」）。サーバー側の正規化と同じ方針。
    final hasChange = _hasChange(proposal);
    if (!hasChange) {
      if (_findFirstContained(normalized, _undoWords) != null) {
        return const OrderInterpretation(intent: OrderIntent.undo);
      }
      if (_findFirstContained(normalized, _editWords) != null) {
        final target = _findEditTarget(normalized);
        if (target != null) {
          return OrderInterpretation(intent: OrderIntent.editField, targetField: target);
        }
      }
    }

    if (_isAddItem(normalized, proposal, context)) {
      return OrderInterpretation(
        proposal: OrderPatchProposal(productQuery: proposal.productQuery),
        intent: OrderIntent.addItem,
      );
    }

    final question = _findQuestion(normalized, proposal);
    if (question != null) {
      return question;
    }
    return OrderInterpretation(proposal: proposal);
  }

  // 別の商品を追加で頼みたい発話か
  //
  // 商品のカスタマイズ語（ホイップ・シロップなど）を含む発話は対象外（従来どおり注文＋未対応指定）。
  // 商品名に含まれる語（「ロイヤルミルクティー」の「ミルク」）はカスタマイズ語として数えない。
  bool _isAddItem(String normalized, OrderPatchProposal proposal, OrderAssistantContext context) {
    final remainder = removeProductName(normalized, context.productNames);
    if (_findFirstContained(remainder, _customizationWords) != null) {
      return false;
    }
    if (_findFirstContained(normalized, _addItemWords) != null) {
      return true;
    }
    return proposal.productQuery != null &&
        _addItemLead.hasMatch(normalized) &&
        _addItemTail.hasMatch(normalized);
  }

  // 注文内容の指定（商品・温度・サイズ・数量・店舗・利用方法）があるか
  bool _hasChange(OrderPatchProposal proposal) {
    return proposal.productQuery != null ||
        proposal.temperature != null ||
        proposal.sizeName != null ||
        proposal.quantity != null ||
        proposal.storeQuery != null ||
        proposal.usage != null;
  }

  // 変えたい項目を語から決める（決められなければ null）
  EditTarget? _findEditTarget(String text) {
    for (final entry in _editTargetWords.entries) {
      if (_findFirstContained(text, entry.value) != null) {
        return entry.key;
      }
    }
    return null;
  }

  // 質問らしい発話を解釈する（質問でなければ null）
  //
  // 温度・サイズ・数量・利用方法の指定があるときは注文として扱う。
  OrderInterpretation? _findQuestion(String text, OrderPatchProposal proposal) {
    if (proposal.temperature != null ||
        proposal.sizeName != null ||
        proposal.quantity != null ||
        proposal.usage != null) {
      return null;
    }

    if (_findFirstContained(text, _priceWords) != null) {
      return const OrderInterpretation(
        intent: OrderIntent.question,
        questionTopic: QuestionTopic.price,
      );
    }
    if (_findFirstContained(text, _questionWords) == null) {
      return null;
    }

    // 店舗の質問（店舗名を含む、または「〇〇って店舗ある？」）
    final storeQuery = proposal.storeQuery ?? _storeAskName.firstMatch(text)?.group(1);
    if (storeQuery != null || _findFirstContained(text, _storeNouns) != null) {
      return OrderInterpretation(
        proposal: OrderPatchProposal(storeQuery: storeQuery),
        intent: OrderIntent.question,
        questionTopic: QuestionTopic.store,
      );
    }

    for (final entry in _categoryWords.entries) {
      if (_findFirstContained(text, entry.value) != null) {
        return OrderInterpretation(
          intent: OrderIntent.question,
          questionTopic: QuestionTopic.menu,
          categoryQuery: entry.key,
        );
      }
    }
    return null;
  }

  OrderPatchProposal _buildProposal(String normalized, OrderAssistantContext context) {
    // 商品名を先に取り除き、残りの文字列から他の指定を読み取る
    // （例: 「ロイヤルミルクティー」の「ミルク」を未対応指定と誤認しない）
    final productName = _findLongestContained(normalized, context.productNames);
    var remainder = normalized;
    String? productQuery;
    if (productName != null) {
      productQuery = productName;
      remainder = remainder.replaceAll(productName.toLowerCase(), ' ');
    } else {
      productQuery = _findFirstContained(remainder, _genericProductWords);
    }

    // 相対的なサイズ（「一番小さいの」など）は名前の指定より優先する。否定・訂正の語があれば決めない
    final relativeSize = hasNegation(remainder) ? null : findRelativeSize(remainder);

    return OrderPatchProposal(
      productQuery: productQuery,
      temperature: findTemperature(remainder),
      sizeName: relativeSize ?? findSizeName(remainder),
      quantity: findQuantity(remainder),
      storeQuery: findStoreQuery(remainder, context.storeNames),
      usage: findUsage(remainder),
      unsupportedRequests: [
        for (final entry in _unsupportedWords.entries)
          if (remainder.contains(entry.key)) entry.value,
      ],
    );
  }

  /// 英字を小文字に、全角数字を半角にそろえる
  ///
  /// [findTemperature] などの抽出関数は、この関数でそろえた文字列を渡す前提。
  static String normalizeText(String text) {
    final buffer = StringBuffer();
    for (final rune in text.toLowerCase().runes) {
      // '０'(0xFF10)〜'９'(0xFF19)
      if (rune >= 0xFF10 && rune <= 0xFF19) {
        buffer.writeCharCode(rune - 0xFF10 + 0x30);
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }

  static String? _findLongestContained(String text, List<String> candidates) {
    String? found;
    for (final candidate in candidates) {
      if (candidate.isEmpty || !text.contains(candidate.toLowerCase())) {
        continue;
      }
      if (found == null || candidate.length > found.length) {
        found = candidate;
      }
    }
    return found;
  }

  static String? _findFirstContained(String text, List<String> words) {
    for (final word in words) {
      if (text.contains(word)) {
        return word;
      }
    }
    return null;
  }

  /// 発話から商品名（最長一致）を取り除いた文字列を返す
  ///
  /// 商品名に含まれる語（例: 「ロイヤルミルクティー」の「ミルク」）を、
  /// 温度・サイズなどの指定と誤認しないために使う。[normalizedText] は [normalizeText] 済みのもの。
  /// 商品名が見つからなければそのまま返す。
  static String removeProductName(String normalizedText, List<String> productNames) {
    final productName = _findLongestContained(normalizedText, productNames);
    if (productName == null) {
      return normalizedText;
    }
    return normalizedText.replaceAll(productName.toLowerCase(), ' ');
  }

  /// 発話に含まれる温度の語をすべて返す（ホット系・アイス系の両方が出ることがある）
  static Set<TemperatureHint> findTemperatures(String text) {
    return {
      if (_findFirstContained(text, _hotWords) != null) TemperatureHint.hot,
      if (_findFirstContained(text, _iceWords) != null) TemperatureHint.ice,
    };
  }

  /// 発話から温度を読み取る（両方の語があるときはホットを優先。無ければ null）
  static TemperatureHint? findTemperature(String text) {
    final temperatures = findTemperatures(text);
    if (temperatures.contains(TemperatureHint.hot)) {
      return TemperatureHint.hot;
    }
    if (temperatures.contains(TemperatureHint.ice)) {
      return TemperatureHint.ice;
    }
    return null;
  }

  /// 発話に含まれるサイズ名（sizes.size_name）をすべて返す（Short, Tall, Grande, GG の順）
  static List<String> findSizeNames(String text) {
    return [
      for (final entry in _sizeWords.entries)
        if (_findFirstContained(text, entry.value) != null) entry.key,
    ];
  }

  /// 発話からサイズ名を読み取る（複数の語があるときは Short, Tall, Grande, GG の順で先のもの）
  static String? findSizeName(String text) {
    final sizeNames = findSizeNames(text);
    return sizeNames.isEmpty ? null : sizeNames.first;
  }

  /// 発話に否定・訂正の語（「じゃなくて」「ではなく」など）が含まれるか
  static bool hasNegation(String text) => _negationWords.hasMatch(text);

  /// 発話から、商品ごとのサイズ一覧に対する相対的な指定を読み取る
  ///
  /// 「一番小さい」「最小」「小さいの」などは [OrderDraftResolver.smallestSize]、
  /// 「一番大きい」「最大」「大きいの」などは [OrderDraftResolver.largestSize] を返す。
  /// どちらの語も無い、または両方が出る発話は null。否定語の判定は呼び出し側（[hasNegation]）で行う。
  /// 実際のサイズ名への解決は、商品のサイズ一覧を知る OrderDraftResolver が行う。
  static String? findRelativeSize(String text) {
    final hasSmallest = _findFirstContained(text, _smallestSizeWords) != null;
    final hasLargest = _findFirstContained(text, _largestSizeWords) != null;
    if (hasSmallest == hasLargest) {
      return null;
    }
    return hasSmallest ? OrderDraftResolver.smallestSize : OrderDraftResolver.largestSize;
  }

  /// 発話から数量を読み取る（範囲の検証はしない）
  static int? findQuantity(String text) {
    final match = _digitQuantity.firstMatch(text);
    if (match != null) {
      return int.tryParse(match.group(1)!);
    }
    for (final entry in _wordQuantities.entries) {
      if (text.contains(entry.key)) {
        return entry.value;
      }
    }
    return null;
  }

  /// 発話から利用方法を読み取る
  static OrderType? findUsage(String text) {
    if (_findFirstContained(text, _insideStoreWords) != null) {
      return OrderType.insideStore;
    }
    if (_findFirstContained(text, _toGoWords) != null) {
      return OrderType.toGo;
    }
    return null;
  }

  /// 発話と店舗名の一覧から、店舗の候補（店舗名・「〇〇店」の〇〇・店舗名の一部）を取り出す
  ///
  /// 見つからなければ null。モデルが店舗の候補を返さなかったときの補完にも使う。
  /// 照合は決定的で、発話本文は保持もログ出力もしない。
  static String? findStoreQuery(String text, List<String> storeNames) {
    // 1. 店舗名そのもの、または末尾の「店」を除いた名称
    final exact = findExactStoreQuery(text, storeNames);
    if (exact != null) {
      return exact;
    }

    final lowerText = text.toLowerCase();
    final coreNames = storeNames.map(_storeCoreName).toList();

    // 2. 「〇〇店」の〇〇
    final suffixMatch = _storeSuffix.firstMatch(lowerText);
    if (suffixMatch != null) {
      return suffixMatch.group(1);
    }

    // 3. 店舗名の一部に含まれる漢字語（例: 「駅前で」→「駅前」）
    String? found;
    for (final match in _kanjiRun.allMatches(lowerText)) {
      final word = match.group(0)!;
      final isStoreWord = coreNames.any((name) => name.contains(word));
      if (isStoreWord && (found == null || word.length > found.length)) {
        found = word;
      }
    }
    return found;
  }

  /// 発話に店舗名そのもの、または末尾の「店」を除いた店舗名が含まれるときだけ、その文字列を返す
  ///
  /// [findStoreQuery] の確度の高い段階だけを切り出したもの。「〇〇店」の正規表現や、
  /// 店舗名の一部に含まれる漢字語の推測は使わない（誤補完しやすいため）。
  /// 店舗名そのものを優先し、どちらも最長一致。見つからなければ null。
  static String? findExactStoreQuery(String text, List<String> storeNames) {
    final lowerText = text.toLowerCase();
    final fullName = _findLongestContained(lowerText, storeNames);
    if (fullName != null) {
      return fullName;
    }
    return _findLongestContained(lowerText, storeNames.map(_storeCoreName).toList());
  }

  /// [findExactStoreQuery] で一致した店舗の、完全な店舗名を返す（見つからなければ null）
  ///
  /// 「東京新宿」と言われても「東京新宿店」を返す。照合側が完全な店名で照合できるようにするため。
  static String? findExactStoreName(String text, List<String> storeNames) {
    final matched = findExactStoreQuery(text, storeNames);
    if (matched == null) {
      return null;
    }
    for (final name in storeNames) {
      if (name == matched || _storeCoreName(name) == matched) {
        return name;
      }
    }
    return null;
  }

  static String _storeCoreName(String storeName) {
    return storeName.endsWith('店') ? storeName.substring(0, storeName.length - 1) : storeName;
  }
}
