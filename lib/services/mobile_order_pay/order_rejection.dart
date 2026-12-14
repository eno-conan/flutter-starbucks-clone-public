import 'package:supabase_flutter/supabase_flutter.dart';

import '../../constants/order_limits.dart';

/// 注文の点数が上限を超えたときの SQLSTATE（`create_order_with_details` の独自コード）。
const String orderItemLimitSqlState = 'ORD01';

/// 注文の回数が上限を超えたときの SQLSTATE（`program_limit_exceeded`）。
const String orderRateLimitSqlState = '54000';

/// 注文の作成がサーバーに拒否された理由を、利用者向けの案内にする。
///
/// 点数の上限（`ORD01`）と回数の上限（`54000`）だけを案内する。他の失敗は null を返し、
/// 呼び出し側が一般的な失敗の表示にする（金額の不一致などは、利用者にできることが無いため）。
/// サーバーの文言には依存せず、コード（SQLSTATE）だけで判定する。
String? orderRejectionMessage(Object error) {
  if (error is! PostgrestException) {
    return null;
  }
  return switch (error.code) {
    orderItemLimitSqlState => orderItemLimitMessage,
    orderRateLimitSqlState => orderRateLimitMessage,
    _ => null,
  };
}
