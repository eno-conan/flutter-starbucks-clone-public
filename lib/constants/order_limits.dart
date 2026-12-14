/// 1 回の注文に含められる商品の合計点数の上限。
///
/// サーバー側の `create_order_with_details`（`c_max_items`）と同じ値にそろえる。
/// 変えるときは、サーバー側のマイグレーションも同時に直す。
const int maxOrderItemCount = 10;

/// 同じ利用者が 1 時間に注文できる回数の上限。
///
/// サーバー側の `create_order_with_details`（`c_max_orders_per_hour`）と同じ値にそろえる。
const int maxOrdersPerHour = 3;

/// 点数の上限を超えたときの案内（カートの警告と、サーバーの拒否の表示で共通）。
const String orderItemLimitMessage = 'オーダーは$maxOrderItemCount点まででお願いします。';

/// 1 時間あたりの回数の上限を超えたときの案内（サーバーの拒否の表示）。
const String orderRateLimitMessage = 'オーダーは、1時間で$maxOrdersPerHour回までです。';

/// 選択中の数量を、あと 1 点増やせるか（カート内の点数 + 選択数量 + 1 が上限以内か）。
bool canIncreaseSelectedCount({required int cartItemCount, required int selectedCount}) =>
    cartItemCount + selectedCount < maxOrderItemCount;

/// 選択中の数量をカートに入れられるか（カート内の点数 + 選択数量が上限以内か）。
bool canAddSelectedCountToCart({required int cartItemCount, required int selectedCount}) =>
    cartItemCount + selectedCount <= maxOrderItemCount;
