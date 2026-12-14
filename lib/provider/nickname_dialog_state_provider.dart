import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/services/logger_service.dart';

/// ニックネームダイアログの状態を管理するクラス
class NicknameDialogState {
  const NicknameDialogState({
    this.hasShownInitDialog = false,
    this.dontShowAgain = false,
    this.isShowing = false,
  });

  final bool hasShownInitDialog;
  final bool dontShowAgain;

  /// ダイアログが現在開いているか（同時に複数開かないための排他制御用）
  final bool isShowing;

  NicknameDialogState copyWith({bool? hasShownInitDialog, bool? dontShowAgain, bool? isShowing}) {
    return NicknameDialogState(
      hasShownInitDialog: hasShownInitDialog ?? this.hasShownInitDialog,
      dontShowAgain: dontShowAgain ?? this.dontShowAgain,
      isShowing: isShowing ?? this.isShowing,
    );
  }
}

/// ニックネームダイアログの状態を管理するNotifier
class NicknameDialogNotifier extends Notifier<NicknameDialogState> {
  /// 「次回から表示しない」を保存するキーの接頭辞
  ///
  /// 1台を複数アカウントで使う場合に、片方の判断がもう片方へ漏れないよう
  /// ユーザーIDごとに分ける。
  static const String _dontShowAgainKeyPrefix = 'nickname_dialog_dont_show_again_';

  @override
  NicknameDialogState build() {
    return const NicknameDialogState();
  }

  /// 初回ダイアログを表示したことをマーク
  void markInitDialogShown() {
    state = state.copyWith(hasShownInitDialog: true);
  }

  /// 端末に保存した「次回から表示しない」を読み込んで状態へ反映する
  ///
  /// アプリを再起動すると状態が初期化されるため、表示の判定前に呼ぶ。
  /// 読み込めないときは状態を変えない（表示する側に倒す）。
  Future<void> loadDontShowAgain(String userId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getBool('$_dontShowAgainKeyPrefix$userId') ?? false;
      state = state.copyWith(dontShowAgain: saved);
    } catch (error) {
      LoggerService.warn('ニックネームダイアログの「次回から表示しない」を読み込めませんでした', error);
    }
  }

  /// 「次回から表示しない」を設定し、端末に保存する
  ///
  /// 保存に失敗してもこの起動中は有効にする。
  Future<void> setDontShowAgain(String userId, {required bool value}) async {
    state = state.copyWith(dontShowAgain: value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('$_dontShowAgainKeyPrefix$userId', value);
    } catch (error) {
      LoggerService.warn('ニックネームダイアログの「次回から表示しない」を保存できませんでした', error);
    }
  }

  /// ダイアログの表示を開始する。既に開いているときは false を返す
  ///
  /// 判定と記録を同期的に行うため、複数の経路から同時に呼ばれても
  /// 表示できるのは1回だけになる。表示を始めたら [finishShowing] で必ず戻す。
  bool tryBeginShowing() {
    if (state.isShowing) {
      return false;
    }
    state = state.copyWith(isShowing: true);
    return true;
  }

  /// ダイアログを閉じたことを記録
  void finishShowing() {
    state = state.copyWith(isShowing: false);
  }

  /// 状態をリセット（新しいセッションの開始時など）
  void reset() {
    state = const NicknameDialogState();
  }
}

final nicknameDialogProvider = NotifierProvider<NicknameDialogNotifier, NicknameDialogState>(
  NicknameDialogNotifier.new,
);
