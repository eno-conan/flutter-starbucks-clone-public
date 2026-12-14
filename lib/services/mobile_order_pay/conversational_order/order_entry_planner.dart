import 'dart:math' as math;

import '../../../constants/order_type.dart';
import '../../../core/models/conversational_order.dart';
import '../../../core/models/mobile_order_history.dart';
import '../../../core/models/store_mobile_order.dart';

/// 初期表示の「前回と同じ」候補
class RecentOrderOption {
  const RecentOrderOption({required this.label, required this.proposal});

  /// 選択肢に表示する文言
  final String label;

  /// 選択時に下書きへ適用する変更案
  ///
  /// 店舗・利用方法は含めない（この後の質問で、その時点の状況から選んでもらう）。
  final OrderPatchProposal proposal;
}

/// 店舗が選択肢に出た理由
enum StoreChoiceReason {
  selected('選択中'),
  lastOrdered('前回の店舗'),
  favorite('お気に入り'),
  nearby('近い店舗');

  const StoreChoiceReason(this.label);

  final String label;
}

/// 店舗の選択肢
class StoreChoice {
  const StoreChoice({required this.store, required this.reason});

  final StoreMobileOrder store;
  final StoreChoiceReason reason;

  /// 選択肢に表示する文言（なぜその店舗が出たかと、分かれば現在地からの距離を添える）
  String get label {
    final distance = OrderEntryPlanner.formatDistance(store.distance);
    return '${store.storeName}（${reason.label}${distance == null ? '' : '・$distance'}）';
  }
}

/// 会話注文の初期表示で出す選択肢を、履歴・選択中の店舗などから決める
///
/// モデルは使わない。入力が同じなら結果も同じになる純粋なロジックとして、
/// 画面や Riverpod から切り離してテストできるようにしている。
class OrderEntryPlanner {
  const OrderEntryPlanner._();

  /// 「前回と同じ」として出す最大件数
  static const int maxRecentOrders = 3;

  /// 店舗の選択肢の最大件数（多いとタップで選ぶ手軽さが失われる）
  static const int maxStoreChoices = 4;

  /// 店舗名が曖昧なときの聞き返しで、距離つきのチップとして出す最大件数
  ///
  /// 一致が多いときは近い順の上位だけを出し、残りは店舗の一覧から選んでもらう。
  /// （[maxStoreChoices] は初期表示・店舗の質問に答える選択肢用で、別の上限）
  static const int maxAmbiguousStoreChoices = 5;

  /// 商品の選択肢の最大件数
  static const int maxProductChoices = 3;

  /// 初期表示で、履歴から作る選択肢（前回と同じ・よく注文する商品）の最大件数
  ///
  /// この後に「ほかの商品を選ぶ」「店舗から選ぶ」が付き、全体で4つ前後になる。
  static const int maxEntryHistoryChoices = 2;

  /// 注文履歴から「前回と同じ」の候補を新しい順に作る
  ///
  /// 初期対応は1商品のため、複数商品を含む注文は候補にしない。
  /// 商品・温度・サイズ・数量が同じ注文は1件にまとめる。
  static List<RecentOrderOption> recentOrders(List<MobileOrderHistory> history) {
    final sorted = [...history]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final seen = <String>{};
    final options = <RecentOrderOption>[];

    for (final order in sorted) {
      if (order.items.length != 1) {
        continue;
      }
      final item = order.items.single;
      final key = '${item.productId}|${item.temperatureTypeId}|${item.sizeId}|${item.count}';
      if (!seen.add(key)) {
        continue;
      }
      options.add(
        RecentOrderOption(
          label: _recentLabel(item),
          proposal: OrderPatchProposal(
            productQuery: item.productName,
            temperature: TemperatureHint.fromTypeName(item.temperatureTypeName),
            sizeName: item.sizeName,
            quantity: item.count,
          ),
        ),
      );
      if (options.length == maxRecentOrders) {
        break;
      }
    }
    return options;
  }

  /// よく注文する商品の名前を、注文回数の多い順に返す
  ///
  /// 回数が同じ場合は、直近に注文した商品を先にする。
  /// 複数商品の注文も、含まれる商品ごとに数える（同じ注文内の重複は1回）。
  static List<String> productChoices(List<MobileOrderHistory> history) {
    final sorted = [...history]..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    final counts = <int, int>{};
    final names = <int, String>{};
    // 新しい注文で初めて現れた順（回数が同じときの並び）
    final recency = <int>[];

    for (final order in sorted) {
      for (final item in order.items) {
        if (!names.containsKey(item.productId)) {
          names[item.productId] = item.productName;
          recency.add(item.productId);
        }
      }
      for (final productId in {for (final item in order.items) item.productId}) {
        counts[productId] = (counts[productId] ?? 0) + 1;
      }
    }

    final ranked = [...recency]
      ..sort((a, b) {
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : recency.indexOf(a).compareTo(recency.indexOf(b));
      });
    return [for (final productId in ranked.take(maxProductChoices)) names[productId]!];
  }

  /// 現在地からの距離（km）を店舗に付け、近い順に並べる
  ///
  /// 座標が不明な店舗は距離を付けず、近い店舗の後ろに元の順序で並べる。
  static List<StoreMobileOrder> sortedByDistance(
    List<StoreMobileOrder> stores, {
    required double latitude,
    required double longitude,
  }) {
    final located = <StoreMobileOrder>[];
    final unknown = <StoreMobileOrder>[];
    for (final store in stores) {
      final storeLatitude = store.latitude;
      final storeLongitude = store.longitude;
      if (storeLatitude == null || storeLongitude == null) {
        unknown.add(store);
        continue;
      }
      located.add(
        store.withDistance(distanceKm(latitude, longitude, storeLatitude, storeLongitude)),
      );
    }
    located.sort((a, b) => a.distance!.compareTo(b.distance!));
    return [...located, ...unknown];
  }

  /// 距離（km）の表示用の文言。分からない（null・0以下）ときは null
  ///
  /// 1km 未満は10m単位のメートル、それ以上は小数1桁のキロメートルで「約」を付ける。
  static String? formatDistance(double? km) {
    if (km == null || km <= 0) {
      return null;
    }
    if (km < 1) {
      return '約${(km * 100).round() * 10}m';
    }
    return '約${km.toStringAsFixed(1)}km';
  }

  /// 2地点間の距離（km）を球面上の最短距離（haversine）で求める
  static double distanceKm(double lat1, double lon1, double lat2, double lon2) {
    const earthRadiusKm = 6371.0;
    double radians(double degrees) => degrees * math.pi / 180;

    final dLat = radians(lat2 - lat1);
    final dLon = radians(lon2 - lon1);
    final a =
        math.pow(math.sin(dLat / 2), 2) +
        math.cos(radians(lat1)) * math.cos(radians(lat2)) * math.pow(math.sin(dLon / 2), 2);
    return 2 * earthRadiusKm * math.asin(math.sqrt(a));
  }

  /// 利用方法の選択肢を、前回と同じものが先頭になる順に返す
  ///
  /// 履歴が無い、または前回が店内なら「店内 → お持ち帰り」の順にする。
  static List<OrderType> usageChoices(List<MobileOrderHistory> history) {
    MobileOrderHistory? latest;
    for (final order in history) {
      if (latest == null || order.createdAt.isAfter(latest.createdAt)) {
        latest = order;
      }
    }
    return latest?.usage == OrderType.toGo.typeValue
        ? const [OrderType.toGo, OrderType.insideStore]
        : const [OrderType.insideStore, OrderType.toGo];
  }

  /// 店舗の選択肢を「選択中 → 前回の店舗 → お気に入り → 近い店舗」の順に作る
  ///
  /// - 現在の店舗一覧に無い店舗、[canOrder] が false の店舗は出さない
  /// - 同じ店舗は1回だけ出す
  /// - 距離が不明（null または 0 以下）の店舗は「近い店舗」として扱わない
  static List<StoreChoice> storeChoices({
    required List<StoreMobileOrder> stores,
    required List<MobileOrderHistory> history,
    required bool Function(StoreMobileOrder store) canOrder,
    StoreMobileOrder? selectedStore,
    Set<String> favoriteStoreNumbers = const {},
  }) {
    final byNumber = {for (final store in stores) store.storeNumber: store};
    final choices = <StoreChoice>[];
    final added = <String>{};

    void add(StoreMobileOrder? store, StoreChoiceReason reason) {
      if (store == null || choices.length >= maxStoreChoices) {
        return;
      }
      if (!canOrder(store) || !added.add(store.storeNumber)) {
        return;
      }
      choices.add(StoreChoice(store: store, reason: reason));
    }

    if (selectedStore != null) {
      add(byNumber[selectedStore.storeNumber], StoreChoiceReason.selected);
    }

    MobileOrderHistory? latest;
    for (final order in history) {
      if (latest == null || order.createdAt.isAfter(latest.createdAt)) {
        latest = order;
      }
    }
    if (latest != null) {
      add(byNumber[latest.storeNumber], StoreChoiceReason.lastOrdered);
    }

    for (final store in stores) {
      if (favoriteStoreNumbers.contains(store.storeNumber)) {
        add(store, StoreChoiceReason.favorite);
      }
    }

    final nearby = stores.where((store) => (store.distance ?? 0) > 0).toList()
      ..sort((a, b) => (a.distance ?? 0).compareTo(b.distance ?? 0));
    for (final store in nearby) {
      add(store, StoreChoiceReason.nearby);
    }
    return choices;
  }

  static String _recentLabel(MobileOrderHistoryItem item) {
    final base = '${item.productName} ${item.temperatureTypeName} ${item.sizeName}';
    return item.count > 1 ? '$base ×${item.count}' : base;
  }
}
