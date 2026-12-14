/// 注文の提供ステータス
///
/// DB 側は `provided_status_enum` 型（Issue #938 のDB設計レビュー Step 2 で
/// text の '0'/'1'/'2'/'99' から移行）。PostgREST は enum を文字列で返すため、
/// 値の受け渡しは [statusValue] の文字列で行う。
enum ProvidedStatus {
  /// 未受付（旧 '0'）
  pending,

  /// 調理中（旧 '1'）
  preparing,

  /// 提供済（旧 '2'）
  provided,

  /// キャンセル（旧 '99'）
  cancelled,
}

/// 提供ステータスの拡張メソッド
extension ProvidedStatusExtension on ProvidedStatus {
  /// DB の provided_status_enum に対応する文字列を返す
  String get statusValue {
    switch (this) {
      case ProvidedStatus.pending:
        return 'pending';
      case ProvidedStatus.preparing:
        return 'preparing';
      case ProvidedStatus.provided:
        return 'provided';
      case ProvidedStatus.cancelled:
        return 'cancelled';
    }
  }

  /// 画面表示用の日本語ラベルを返す
  String get displayName {
    switch (this) {
      case ProvidedStatus.pending:
        return '未受付';
      case ProvidedStatus.preparing:
        return '準備完了';
      case ProvidedStatus.provided:
        return '受取済';
      case ProvidedStatus.cancelled:
        return 'キャンセル';
    }
  }
}

/// ProvidedStatusに関する追加のヘルパー機能
class ProvidedStatusHelper {
  /// DB から受け取った文字列に対応する ProvidedStatus を返す
  ///
  /// 未知の値は [ProvidedStatus.pending] として扱う。
  static ProvidedStatus fromValue(String? value) {
    switch (value) {
      case 'pending':
        return ProvidedStatus.pending;
      case 'preparing':
        return ProvidedStatus.preparing;
      case 'provided':
        return ProvidedStatus.provided;
      case 'cancelled':
        return ProvidedStatus.cancelled;
      default:
        return ProvidedStatus.pending;
    }
  }

  /// DB から受け取った文字列に対応する ProvidedStatus を返す。不明な値（null を含む）は null。
  static ProvidedStatus? tryFromValue(String? value) {
    for (final status in ProvidedStatus.values) {
      if (status.statusValue == value) {
        return status;
      }
    }
    return null;
  }

  /// 受取待ち（未受付・調理中）とみなすステータスの文字列一覧
  static List<String> get awaitingPickupValues => [
    ProvidedStatus.pending.statusValue,
    ProvidedStatus.preparing.statusValue,
  ];
}
