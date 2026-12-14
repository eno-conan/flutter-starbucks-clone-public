import '../../../constants/order_type.dart';
import '../../../core/models/conversational_order.dart';
import '../../../core/models/product_detail.dart';

/// 商品詳細の取得関数（見つからない・販売停止の場合は null）
typedef ProductDetailLoader = Future<ProductDetail?> Function(int productId);

/// 変更案を下書きへ適用した結果
class DraftUpdateResult {
  const DraftUpdateResult({
    required this.draft,
    required this.reply,
    this.choices = const [],
    this.ambiguousStores = const [],
    this.nearestStoreRequested = false,
    this.needsClarification = false,
    this.needsSizeChoice = false,
  });

  final OrderDraft draft;

  /// アシスタントの返信（検証済みの下書きから組み立てる）
  final String reply;

  /// 返信に添える選択肢（タップすると発話として送信される）
  final List<String> choices;

  /// 店舗名が曖昧で、複数の店舗に一致したときの、一致したすべての店舗（カタログの順）
  ///
  /// 件数の絞り込みと距離の付与は、現在地を知っている画面側で行う。
  /// 店舗の聞き返しでは [choices] は空になる（商品の聞き返しが先のときは商品の [choices] だけを出す）。
  final List<CatalogStore> ambiguousStores;

  /// 店舗の指定が場所の目安を表す一般語（「駅前」「近く」など）で、現在地から近い店舗を提案するか
  ///
  /// true のとき [ambiguousStores] は空で、近い順の店舗の選択肢は現在地を知る画面側が作る。
  /// 判定は [OrderDraftResolver.isGenericStoreQuery]。
  final bool nearestStoreRequested;

  /// 指定が曖昧で、[choices]、[ambiguousStores] または近い順の店舗から選び直してもらう必要があるか
  ///
  /// false の場合の [choices] は次の質問への答え（温度・サイズなど）で、
  /// 画面側で変更案を直接適用する選択肢に置き換えられる。
  final bool needsClarification;

  /// 指定されたサイズが商品に無く、商品のサイズをタップで選び直してもらう必要があるか
  ///
  /// true のとき [choices] は商品のサイズ名で、返信は「〜からお選びください」の案内で終わる
  /// （ほかの項目の次の質問は重ねない。選択肢の対象とずれるため）。
  /// 選択肢の実体は画面状態を持つ側（Provider）が作る。
  final bool needsSizeChoice;
}

/// 注文変更案をカタログと照合して下書きに適用する
///
/// AI の出力はここで全項目検証し、カタログに存在するID・価格だけを下書きに入れる。
/// 曖昧な指定・未対応の指定は黙って適用せず、返信で利用者に伝える。
class OrderDraftResolver {
  const OrderDraftResolver({required this.loadProductDetail});

  /// 1商品あたりの最大数量
  static const int maxQuantity = 10;

  // 商品の聞き返し時に提示する候補の上限（店舗は OrderEntryPlanner.maxAmbiguousStoreChoices）
  static const int _maxChoices = 8;

  /// 店名ではなく場所の目安を表す一般語
  ///
  /// 店舗の指定がこれらだけのときは、店名の一致ではなく現在地から近い順で店舗を提案する。
  /// 「新宿」「仙台駅前」のように店名の一部になりうる語は含めない（完全一致で判定する）。
  static const List<String> genericStoreTerms = [
    '駅前',
    '駅',
    '駅近',
    '近く',
    '近所',
    '近隣',
    '最寄り',
    '最寄',
    '近い店',
    '近い',
  ];

  // 一般語の後ろに付けても一般語として扱う語（長いものを先に並べる）
  static const List<String> _genericStoreSuffixes = [
    'のお店',
    'の店',
    'お店',
    'あたり',
    '辺り',
    '付近',
    '周辺',
    '店',
  ];

  static final RegExp _whitespace = RegExp(r'\s+');

  /// 「一番小さい」などの相対的な指定を表す [OrderPatchProposal.sizeName] の値（その商品の先頭のサイズ）
  ///
  /// 商品ごとのサイズ一覧はモデルが知らないため、アプリが商品確定後に実際のサイズへ解決する。
  static const String smallestSize = '最小';

  /// 「一番大きい」などの相対的な指定を表す [OrderPatchProposal.sizeName] の値（その商品の末尾のサイズ）
  static const String largestSize = '最大';

  // 環境によって表記が混在する、同じサイズの別名（Short と Small。比較用に小文字にそろえる）
  static const String _shortSizeKey = 'short';
  static const String _smallSizeAlias = 'small';

  /// 現在地から近い店舗を提案するときの聞き返しの文面
  static const String nearestStoreQuestion = '現在地から近い店舗です。どちらの店舗ですか？';

  final ProductDetailLoader loadProductDetail;

  /// 店舗の指定 [query] が、店名ではなく場所の目安を表す一般語だけか
  ///
  /// 空白と「の店」「のお店」「店」「あたり」などの付随語を除いて、
  /// [genericStoreTerms] のどれかと完全に一致するときだけ true。
  static bool isGenericStoreQuery(String query) {
    final compact = query.replaceAll(_whitespace, '');
    if (genericStoreTerms.contains(compact)) {
      return true;
    }
    for (final suffix in _genericStoreSuffixes) {
      if (compact.endsWith(suffix)) {
        return genericStoreTerms.contains(compact.substring(0, compact.length - suffix.length));
      }
    }
    return false;
  }

  /// 変更案を下書きへ適用する
  ///
  /// [nearestStoresAvailable] は、現在地から近い順に提案できる店舗があるか（画面側が判断する）。
  /// 店舗の指定が一般語でこれが true のときだけ、店名の一致を使わず
  /// [DraftUpdateResult.nearestStoreRequested] を立てて近い店舗を提案する。
  Future<DraftUpdateResult> apply({
    required OrderDraft draft,
    required OrderPatchProposal proposal,
    required OrderCatalog catalog,
    bool nearestStoresAvailable = false,
  }) async {
    final notes = <String>[];
    var ambiguityChoices = <String>[];
    var ambiguousStores = const <CatalogStore>[];
    var nearestStoreRequested = false;
    var next = draft;

    if (proposal.isEmpty) {
      notes.add(
        'すみません、注文内容を読み取れませんでした。'
        '商品・サイズ・店舗などを具体的に教えてください。'
        '\n（例：新宿店でアイスのカフェラテをトール、持ち帰りで）',
      );
    }

    // 1. 商品
    final productQuery = proposal.productQuery;
    if (productQuery != null) {
      final candidates = matchProducts(productQuery, catalog.products);
      if (candidates.isEmpty) {
        notes.add('「$productQuery」はメニューに見つかりませんでした。');
      } else if (candidates.length > 1) {
        notes.add('「$productQuery」に当てはまる商品が複数あります。どれにしますか？');
        ambiguityChoices = candidates.map((p) => p.name).take(_maxChoices).toList();
      } else if (candidates.single.id != next.productId) {
        final detail = await loadProductDetail(candidates.single.id);
        if (detail == null) {
          notes.add('「${candidates.single.name}」は現在ご注文いただけません。');
        } else {
          next = next.withProduct(detail);
        }
      }
    }

    // 2. 温度・サイズ（商品確定前の指定はヒントとして保持し、商品確定時に照合する）
    if (proposal.temperature != null) {
      next = next.copyWith(temperatureHint: proposal.temperature);
    }
    if (proposal.sizeName != null) {
      next = next.copyWith(sizeHint: proposal.sizeName);
    }
    var sizeUnavailable = false;
    if (next.product != null) {
      final resolved = _resolveOptions(next, notes);
      next = resolved.draft;
      sizeUnavailable = resolved.sizeUnavailable;
    }

    // 3. 数量
    final quantity = proposal.quantity;
    if (quantity != null) {
      if (quantity >= 1 && quantity <= maxQuantity) {
        next = next.copyWith(quantity: quantity);
      } else {
        notes.add('数量は1〜$maxQuantity個で指定してください。');
      }
    }

    // 4. 店舗
    final storeQuery = proposal.storeQuery;
    if (storeQuery != null && nearestStoresAvailable && isGenericStoreQuery(storeQuery)) {
      // 場所の目安を表す一般語は店名と照合せず、現在地から近い店舗を提案する
      // （商品の聞き返しを優先し、選択肢は1種類だけ提示する。近い順の店舗は画面側が作る）
      notes.add(nearestStoreQuestion);
      nearestStoreRequested = ambiguityChoices.isEmpty;
    } else if (storeQuery != null) {
      final candidates = matchStores(storeQuery, catalog.stores);
      if (candidates.isEmpty) {
        notes.add('「$storeQuery」に当てはまる店舗が見つかりませんでした。');
      } else if (candidates.length > 1) {
        notes.add('「$storeQuery」に当てはまる店舗が複数あります。どちらの店舗ですか？');
        // 商品の聞き返しを優先し、選択肢は1種類だけ提示する
        // （店舗は件数の絞り込みと距離の付与を画面側で行うため、一致した店舗をそのまま返す）
        if (ambiguityChoices.isEmpty) {
          ambiguousStores = candidates;
        }
      } else {
        next = next.copyWith(
          storeNumber: candidates.single.storeNumber,
          storeName: candidates.single.storeName,
        );
      }
    }

    // 5. 利用方法
    if (proposal.usage != null) {
      next = next.copyWith(usage: proposal.usage);
    }

    // 6. 未対応の指定
    if (proposal.unsupportedRequests.isNotEmpty) {
      notes.add('次の指定にはまだ対応していないため、反映していません：${proposal.unsupportedRequests.join('、')}');
    }

    // 変更内容の要約（変わった項目があるときだけ、先頭に置く）
    final changes = describeChanges(draft, next);
    final summary = [
      if (changes.isNotEmpty) '内容を更新しました（${changes.join('、')}）',
      ?_pendingNotice(draft, next),
    ];

    // 聞き返し中は次の質問を重ねない
    if (ambiguityChoices.isNotEmpty || ambiguousStores.isNotEmpty || nearestStoreRequested) {
      return DraftUpdateResult(
        draft: next,
        reply: [...summary, ...notes].join('\n'),
        choices: ambiguityChoices,
        ambiguousStores: ambiguousStores,
        nearestStoreRequested: nearestStoreRequested,
        needsClarification: true,
      );
    }

    final question = nextQuestion(next);

    // 指定されたサイズが選べないときは、案内のあとにサイズの選択肢を出す。
    // サイズ以外の項目の質問を重ねると、選択肢（サイズ）と質問がずれるため重ねない。
    // 次に聞く項目がサイズなら、従来どおり「サイズはどれにしますか？」を続ける。
    if (sizeUnavailable && askField(next) != DraftField.size) {
      return DraftUpdateResult(
        draft: next,
        reply: [...summary, ...notes].join('\n'),
        choices: next.product?.sizeList ?? const <String>[],
        needsSizeChoice: true,
      );
    }
    return DraftUpdateResult(
      draft: next,
      reply: [...summary, ...notes, question.text].join('\n'),
      choices: question.choices,
      needsSizeChoice: sizeUnavailable,
    );
  }

  // 商品が決まる前に受けた温度・サイズの指定を受け付けたことを伝える（今回の発話で変わったときだけ）
  static String? _pendingNotice(OrderDraft before, OrderDraft after) {
    final changed =
        before.pendingTemperature != after.pendingTemperature ||
        before.pendingSize != after.pendingSize;
    final pending = describePending(after);
    if (!changed || pending.isEmpty) {
      return null;
    }
    return '${pending.join('・')}は商品が決まったら反映します。';
  }

  /// 商品が決まる前に受けた温度・サイズの指定の表示名（温度、サイズの順）
  static List<String> describePending(OrderDraft draft) {
    return [?draft.pendingTemperature?.label, ?pendingSizeLabel(draft.pendingSize)];
  }

  /// 商品確定前のサイズの指定（ヒント）の表示名。相対的な指定は言い換える
  static String? pendingSizeLabel(String? sizeHint) {
    return switch (sizeHint) {
      smallestSize => '一番小さいサイズ',
      largestSize => '一番大きいサイズ',
      _ => sizeHint,
    };
  }

  /// 次に聞く項目（すべて決まっていれば null）
  static DraftField? askField(OrderDraft draft) {
    final missing = draft.missingFields;
    return missing.isEmpty ? null : missing.first;
  }

  /// 利用方法の表示名（選択肢・要約で使う）
  static String usageLabel(OrderType usage) {
    switch (usage) {
      case OrderType.insideStore:
        return '店内';
      case OrderType.toGo:
        return 'お持ち帰り';
      case OrderType.driveThru:
        return 'ドライブスルー';
    }
  }

  /// 下書きの内容が変わったか（温度・サイズの未解決の指定も含む）
  static bool isChanged(OrderDraft before, OrderDraft after) {
    return before.productId != after.productId ||
        before.temperatureTypeId != after.temperatureTypeId ||
        before.sizeId != after.sizeId ||
        before.unitPrice != after.unitPrice ||
        before.quantity != after.quantity ||
        before.storeNumber != after.storeNumber ||
        before.usage != after.usage ||
        before.temperatureHint != after.temperatureHint ||
        before.sizeHint != after.sizeHint;
  }

  /// 変わった項目を「項目：前 → 後」の形で並べる
  ///
  /// 前が未選択なら「項目：後」、後が未選択なら「項目：前 → 未選択」にする。
  /// 変更の要約と、取り消した内容の表示の両方で使う。
  static List<String> describeChanges(OrderDraft before, OrderDraft after) {
    final changes = <String>[];

    void add(String label, String? from, String? to) {
      if (from == to) {
        return;
      }
      changes.add(from == null ? '$label：$to' : '$label：$from → ${to ?? '未選択'}');
    }

    add('商品', before.productName, after.productName);
    add('温度', before.temperatureName, after.temperatureName);
    add('サイズ', before.sizeName, after.sizeName);
    add('数量', '${before.quantity}', '${after.quantity}');
    add('店舗', before.storeName, after.storeName);
    add(
      '利用方法',
      before.usage == null ? null : usageLabel(before.usage!),
      after.usage == null ? null : usageLabel(after.usage!),
    );
    return changes;
  }

  /// 下書きの状態から次に聞く内容を決める
  static ({String text, List<String> choices}) nextQuestion(OrderDraft draft) {
    final missing = draft.missingFields;
    if (missing.isEmpty) {
      return (text: 'この内容で注文確認画面に反映できます。修正があれば続けて入力してください。', choices: const <String>[]);
    }

    final product = draft.product;
    switch (missing.first) {
      case DraftField.product:
        return (text: 'ご注文の商品を教えてください。（例：アイスのカフェラテをトールで）', choices: const <String>[]);
      case DraftField.temperature:
        {
          final labels = [
            for (final typeName in product?.temperatureTypeList ?? const <String>[])
              TemperatureHint.fromTypeName(typeName)?.label ?? typeName,
          ];
          final text = labels.length == 1
              ? '温度は${labels.single}のみです。よろしいですか？'
              : '${labels.join('と')}のどちらにしますか？';
          return (text: text, choices: labels);
        }
      case DraftField.size:
        return (text: 'サイズはどれにしますか？', choices: product?.sizeList ?? const <String>[]);
      case DraftField.store:
        return (text: '受け取る店舗を教えてください。（例：新宿店）', choices: const <String>[]);
      case DraftField.usage:
        return (text: '店内で召し上がりますか？お持ち帰りですか？', choices: const ['店内', 'お持ち帰り']);
    }
  }

  /// 商品名で照合する（完全一致を優先し、なければ部分一致の候補を返す）
  static List<CatalogProduct> matchProducts(String query, List<CatalogProduct> products) {
    final exact = products.where((p) => p.name == query).toList();
    if (exact.isNotEmpty) {
      return exact;
    }
    return products.where((p) => p.name.contains(query)).toList();
  }

  /// 店舗名で照合する（完全一致を優先し、なければ部分一致の候補を返す）
  static List<CatalogStore> matchStores(String query, List<CatalogStore> stores) {
    final exact = stores.where((s) => s.storeName == query).toList();
    if (exact.isNotEmpty) {
      return exact;
    }
    return stores.where((s) => s.storeName.contains(query)).toList();
  }

  // サイズのヒントが指す、商品のサイズ一覧での位置（見つからなければ -1）
  //
  // 相対的な指定（[smallestSize] / [largestSize]）は先頭・末尾のサイズ。
  // 名前は大文字小文字を無視し、Short と Small は同じサイズとして扱う。
  static int _sizeIndex(List<String> sizeList, List<int> sizeIds, String hint) {
    if (sizeList.isEmpty) {
      return -1;
    }
    if (hint == smallestSize) {
      return _extremeSizeIndex(sizeList, sizeIds, largest: false);
    }
    if (hint == largestSize) {
      return _extremeSizeIndex(sizeList, sizeIds, largest: true);
    }
    final key = _sizeKey(hint);
    return sizeList.indexWhere((name) => _sizeKey(name) == key);
  }

  // 最小・最大のサイズの index。サイズの並びは取得順に依存するため、size_id（小さいサイズほど小さい）で決める。
  // size_id が使えないときだけ、先頭・末尾にする。
  static int _extremeSizeIndex(List<String> sizeList, List<int> sizeIds, {required bool largest}) {
    var best = -1;
    for (var i = 0; i < sizeList.length && i < sizeIds.length; i++) {
      if (sizeIds[i] <= 0) {
        continue;
      }
      if (best < 0 || (largest ? sizeIds[i] > sizeIds[best] : sizeIds[i] < sizeIds[best])) {
        best = i;
      }
    }
    return best >= 0 ? best : (largest ? sizeList.length - 1 : 0);
  }

  static String _sizeKey(String name) {
    final lower = name.trim().toLowerCase();
    return lower == _smallSizeAlias ? _shortSizeKey : lower;
  }

  // 温度・サイズのヒントを商品のカタログIDに解決する
  //
  // sizeUnavailable は、指定されたサイズが商品に無く、案内だけで解決できなかったことを表す。
  ({OrderDraft draft, bool sizeUnavailable}) _resolveOptions(OrderDraft draft, List<String> notes) {
    final product = draft.product!;
    var next = draft;
    var sizeUnavailable = false;

    // 温度
    final temperatureHint = next.temperatureHint;
    final temperatureIndex = temperatureHint == null
        ? (next.temperatureTypeId == null && product.temperatureTypeList.length == 1 ? 0 : -1)
        : product.temperatureTypeList.indexWhere(
            (name) => TemperatureHint.fromTypeName(name) == temperatureHint,
          );
    if (temperatureIndex >= 0 && _hasValidId(product.temperatureTypeIds, temperatureIndex)) {
      final typeName = product.temperatureTypeList[temperatureIndex];
      next = next.copyWith(
        temperatureTypeId: product.temperatureTypeIds[temperatureIndex],
        temperatureName: TemperatureHint.fromTypeName(typeName)?.label ?? typeName,
        clearTemperatureHint: true,
      );
    } else if (temperatureHint != null) {
      final available = product.temperatureTypeList
          .map((name) => TemperatureHint.fromTypeName(name)?.label ?? name)
          .join('・');
      notes.add('${product.name}は$availableのみご用意しています。');
      next = next.copyWith(clearTemperatureHint: true);
    }

    // サイズ
    final sizeHint = next.sizeHint;
    final sizeIndex = sizeHint == null
        ? (next.sizeId == null && product.sizeList.length == 1 ? 0 : -1)
        : _sizeIndex(product.sizeList, product.sizeIds, sizeHint);
    if (sizeIndex >= 0 &&
        _hasValidId(product.sizeIds, sizeIndex) &&
        sizeIndex < product.price.length) {
      next = next.copyWith(
        sizeId: product.sizeIds[sizeIndex],
        sizeName: product.sizeList[sizeIndex],
        unitPrice: product.price[sizeIndex],
        clearSizeHint: true,
      );
    } else if (sizeHint != null) {
      notes.add('${product.name}のサイズは${product.sizeList.join('・')}からお選びください。');
      next = next.copyWith(clearSizeHint: true);
      sizeUnavailable = true;
    }

    return (draft: next, sizeUnavailable: sizeUnavailable);
  }

  bool _hasValidId(List<int> ids, int index) => index < ids.length && ids[index] > 0;
}
