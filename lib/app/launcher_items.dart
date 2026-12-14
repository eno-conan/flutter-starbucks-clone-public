import '../screens/starbucks_store_side/mobileorder/orders.dart';
import '../screens/starbucks_user_side/home/main.dart';

/// ランチャー画面の項目一覧（利用者側・店舗側の 2 件）。
///
/// 並び順が表示順。先頭が上の領域（薄い緑）、2 番目が下の領域（濃い緑）になる。
final List<LauncherItem> launcherItems = [
  LauncherItem(
    routeName: Home.routeName,
    label: 'Starbucks User Side',
    tag: 'USER',
    description: '注文・ポイント・店舗検索',
    initial: 'U',
  ),
  LauncherItem(
    routeName: StoreSideOrderList.routeName,
    label: 'Starbucks Store Side',
    tag: 'STORE',
    description: 'モバイルオーダーの受付・管理',
    initial: 'S',
  ),
];

/// 店舗アカウントのランチャー画面。利用者側の項目は出さない。
///
/// 店舗アカウントは、利用者側へ入れない（入口は `StoreAccountGuard` でも塞いでいる）。
final List<LauncherItem> storeSideLauncherItems = launcherItems
    .where((item) => item.routeName == StoreSideOrderList.routeName)
    .toList();

class LauncherItem {
  LauncherItem({
    required this.routeName,
    required this.label,
    required this.tag,
    required this.description,
    required this.initial,
  });
  final String routeName;

  /// 領域の見出し
  final String label;

  /// 見出しの上に出す小さな区分（USER / STORE）
  final String tag;

  /// 見出しの下に出す 1 行の説明
  final String description;

  /// 領域の背景に薄く敷く 1 文字（装飾）
  final String initial;
}
