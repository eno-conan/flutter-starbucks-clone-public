/// 画面をまたいで使うルートのパス。
///
/// `shared/` の部品が、遷移先の画面クラスを import せずに遷移できるようにする
/// （`shared` は `screens` を import しない。test/tool/layer_imports_test.dart）。
/// 各画面の `routeName` は、ここの値を参照する。
abstract final class RoutePaths {
  static const String login = '/starbucks_login_page';
  static const String preSignup = '/starbucks_pre_signup_page';
  static const String payPayment = '/pay_payment_page';
  static const String storeSideOrderList = '/starbucks_store_side_home';
}
