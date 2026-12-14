///データべース関数（rpc）の定義
class Rpcs {
  // 有効期限切れしていないポイントを取得する関数
  static const String getTotalPointsWithExpirationFlagZero =
      'get_total_points_with_expiration_flag_zero';
  // ドライブスルー対象店舗かどうかを取得する関数
  static const String getSelectStoreDriveThruStatus = 'get_select_store_drive_thru_status';
  // モバイルオーダーのユーザー情報取得
  static const String getUserOrders = 'get_user_orders';
  // 店舗の待ち時間情報を取得
  static const String getStoreWaitTimes = 'get_store_wait_times';
  // 現在地に近い店舗を取得する関数
  static const String getNearbyStores = 'get_nearby_stores';
  // 商品情報を取得
  static const String getProductsWithSizesAndCategories = 'get_products_with_sizes_and_categories';
  // 選択商品の情報を取得
  static const String getProductById = 'get_product_by_id';
  // カート詳細情報を取得
  static const String getCartDetails = 'get_cart_details';
  // カート概要と店舗情報を取得
  static const String getCartWithStore = 'get_cart_with_store';
  // 注文情報を一括登録（概要と詳細）
  static const String createOrderWithDetails = 'create_order_with_details';
  // 獲得スター数の計算を行う関数
  static const String handleStarAcquisition = 'handle_star_acquisition';
  // 利用した場合のスター数残高を取得する関数
  static const String useStarPoints = 'use_star_points';
  // 未使用チケット（有効期限内）を取得する関数
  static const String getUserAvailableTickets = 'get_user_available_tickets';
  // 使用済チケット（有効期限内）を取得する関数
  static const String getUserUsedTickets = 'get_user_used_tickets';
  // 仮会員をトークンから取得する関数（有効期限内のみ）
  static const String getPreSignupUserByToken = 'get_pre_signup_user_by_token';
  // 店舗側
  static const String getStoreOrders = 'get_store_order_list';
  // 店舗側の注文の提供状態を更新する関数（担当店舗の検証・遷移の検証・競合検知を DB 側で行う）
  static const String updateStoreOrderStatus = 'update_store_order_status';
}
