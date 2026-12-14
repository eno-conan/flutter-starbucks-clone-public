import 'package:flutter/material.dart';

extension TimeOfDayFormatExtension on TimeOfDay {
  /// TimeOfDayを "HH:mm" 形式の文字列に変換する
  /// 例: TimeOfDay(hour: 21, minute: 30) → "21:30"
  String toHHmm() {
    final h = hour.toString().padLeft(2, '0');
    final m = minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}
