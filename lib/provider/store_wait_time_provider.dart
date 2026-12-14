import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants/supabase_rpcs.dart';
import '../core/models/store_wait_time.dart';
import '../core/services/logger_service.dart';
import 'supabase_client_provider.dart';

/// 店舗待ち時間の状態クラス
class StoreWaitTimeState {
  const StoreWaitTimeState({this.storeWaitTimes = const {}, this.isLoading = false, this.error});

  final Map<String, StoreWaitTime> storeWaitTimes;
  final bool isLoading;
  final String? error;

  StoreWaitTimeState copyWith({
    Map<String, StoreWaitTime>? storeWaitTimes,
    bool? isLoading,
    String? error,
  }) {
    return StoreWaitTimeState(
      storeWaitTimes: storeWaitTimes ?? this.storeWaitTimes,
      isLoading: isLoading ?? this.isLoading,
      error: error,
    );
  }
}

/// 店舗待ち時間の Notifier
class StoreWaitTimeNotifier extends Notifier<StoreWaitTimeState> {
  @override
  StoreWaitTimeState build() => const StoreWaitTimeState();

  Future<void> fetchStoreWaitTimes() async {
    state = state.copyWith(isLoading: true);
    LoggerService.info('店舗待ち時間取得開始');
    try {
      final supabase = ref.watch(supabaseClientProvider);
      final today = DateTime.now();
      final month = today.month.toString().padLeft(2, '0');
      final day = today.day.toString().padLeft(2, '0');
      final dateStr = '${today.year}-$month-$day';

      final response = await supabase.rpc<List<dynamic>>(
        Rpcs.getStoreWaitTimes,
        params: {'p_date': dateStr},
      );

      final map = <String, StoreWaitTime>{};
      // LoggerService.info(response.toString());
      for (final item in response) {
        final wt = StoreWaitTime.fromJson(item as Map<String, dynamic>);
        map[wt.storeNumber] = wt;
      }

      state = state.copyWith(storeWaitTimes: map, isLoading: false);
      LoggerService.info('店舗待ち時間取得完了: ${map.length}件');
    } catch (e) {
      LoggerService.warn('店舗待ち時間取得に失敗しました', e);
      state = state.copyWith(isLoading: false, error: e.toString());
    }
  }
}

/// 店舗待ち時間 Provider
final storeWaitTimeProvider = NotifierProvider<StoreWaitTimeNotifier, StoreWaitTimeState>(
  StoreWaitTimeNotifier.new,
);
