import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/services/logger_service.dart';
import '../services/mobile_order_pay/conversational_order/speech_input.dart';
import '../services/mobile_order_pay/conversational_order/speech_to_text_input.dart';

/// 音声入力の状態
enum SpeechInputStatus {
  /// 待機中
  idle,

  /// 話している内容を聞き取り中
  listening,

  /// 準備中（権限の確認など）、または停止後に確定結果を待っている
  processing,

  /// 結果を得られなかった（理由は [SpeechInputState.failure]）
  error,
}

/// 確定した認識結果
///
/// [id] は結果ごとに増える番号。画面は「新しい [id] の結果が届いたとき」にだけ入力欄へ流し、
/// 同じ結果を二重に反映しない。
class SpeechInputResult {
  const SpeechInputResult({required this.id, required this.text});
  final int id;
  final String text;
}

/// 音声入力の状態
class SpeechInputState {
  const SpeechInputState({
    this.status = SpeechInputStatus.idle,
    this.partialText = '',
    this.result,
    this.failure,
  });

  final SpeechInputStatus status;

  /// 認識中の途中の文字列（表示用。確定した発話ではない）
  final String partialText;

  /// 直近に確定した認識結果（次の認識を始めるまで保持する）
  final SpeechInputResult? result;

  /// [SpeechInputStatus.error] のときの理由
  final SpeechInputFailure? failure;

  /// 認識の開始・停止を受け付けない状態か
  bool get isBusy =>
      status == SpeechInputStatus.listening || status == SpeechInputStatus.processing;
}

/// 音声入力を管理するNotifier
///
/// 音声は「確定テキストを入力欄へ流す入力アダプター」として扱う。
/// 注文の送信（`ConversationalOrderNotifier.send`）や下書きは触らない。
/// 途中の認識文字列は [SpeechInputState.partialText] に表示用として持つだけで、
/// 確定した結果（[SpeechInputState.result]）だけを画面が入力欄へ流す。
///
/// 認識1回ごとに世代番号を持ち、取消・完了・失敗のあとに遅れて届いたイベントは破棄する
/// （認識イベントの重複で、同じ発話を二重に反映しないため）。
class SpeechInputNotifier extends Notifier<SpeechInputState> {
  SpeechInputNotifier({this.finalizeTimeout = defaultFinalizeTimeout});

  /// 認識する言語
  static const String localeId = 'ja-JP';

  /// 停止してから確定結果を待つ時間の既定値
  static const Duration defaultFinalizeTimeout = Duration(seconds: 5);

  /// 停止してから確定結果を待つ時間。超えたら途中の文字列を結果にする（無ければ失敗）
  final Duration finalizeTimeout;

  late SpeechInput _input;
  StreamSubscription<SpeechInputEvent>? _subscription;
  Timer? _finalizeTimer;

  // 認識1回ごとの世代番号。終了・取消のたびに進め、古い認識のイベントを破棄する
  int _session = 0;
  int _resultCount = 0;

  @override
  SpeechInputState build() {
    _input = ref.watch(speechInputProvider);
    ref.onDispose(() {
      _endSession();
      _cancelInput();
    });
    return const SpeechInputState();
  }

  /// 押して話す：認識を始める
  ///
  /// 認識中・準備中は何もしない（二重タップで認識を重ねない）。
  Future<void> startListening() async {
    if (state.isBusy) {
      return;
    }
    _endSession();
    final session = _session;
    state = const SpeechInputState(status: SpeechInputStatus.processing);

    final SpeechInputAvailability availability;
    try {
      availability = await _input.initialize();
    } catch (error) {
      if (!_isStale(session)) {
        _fail(SpeechInputFailure.unknown, error: error);
      }
      return;
    }
    if (_isStale(session)) {
      return;
    }
    switch (availability) {
      case SpeechInputAvailability.permissionDenied:
        _fail(SpeechInputFailure.permissionDenied);
        return;
      case SpeechInputAvailability.unavailable:
        _fail(SpeechInputFailure.unavailable);
        return;
      case SpeechInputAvailability.available:
        break;
    }

    try {
      _subscription = _input
          .listen(localeId: localeId)
          .listen(
            (event) => _onEvent(session, event),
            onError: (Object error) {
              if (!_isStale(session)) {
                _fail(SpeechInputFailure.unknown, error: error);
              }
            },
            onDone: () => _onDone(session),
          );
    } catch (error) {
      _fail(SpeechInputFailure.unknown, error: error);
      return;
    }
    state = const SpeechInputState(status: SpeechInputStatus.listening);
  }

  /// 話し終えた：録音を止めて、確定結果を待つ
  Future<void> stopListening() async {
    if (state.status != SpeechInputStatus.listening) {
      return;
    }
    final session = _session;
    state = SpeechInputState(status: SpeechInputStatus.processing, partialText: state.partialText);
    _finalizeTimer = Timer(finalizeTimeout, () => _onFinalizeTimeout(session));
    try {
      await _input.stop();
    } catch (error) {
      if (!_isStale(session)) {
        _fail(SpeechInputFailure.unknown, error: error);
      }
    }
  }

  /// 取消：認識を打ち切り、結果を捨てて待機に戻る（失敗の表示も消える）
  Future<void> cancel() async {
    _endSession();
    state = const SpeechInputState();
    await _cancelInputSafely();
  }

  void _onEvent(int session, SpeechInputEvent event) {
    if (_isStale(session)) {
      return;
    }
    switch (event) {
      case SpeechPartialResult(:final text):
        state = SpeechInputState(status: state.status, partialText: text);
      case SpeechFinalResult(:final text):
        _accept(text);
      case SpeechInputFailed(:final failure):
        _fail(failure);
    }
  }

  // 確定結果なしで認識が終わった。途中の文字列があればそれを結果にし、無ければ無音として扱う
  void _onDone(int session) {
    if (_isStale(session)) {
      return;
    }
    final partial = state.partialText;
    if (partial.trim().isEmpty) {
      _fail(SpeechInputFailure.noSpeech);
    } else {
      _accept(partial);
    }
  }

  // 停止後、確定結果が時間内に届かなかった。認識を打ち切ったうえで、途中の文字列があれば結果にする
  void _onFinalizeTimeout(int session) {
    if (_isStale(session)) {
      return;
    }
    final partial = state.partialText;
    _cancelInput();
    if (partial.trim().isEmpty) {
      _fail(SpeechInputFailure.timeout);
    } else {
      _accept(partial);
    }
  }

  // 確定した結果を採用する。空なら無音として失敗にする
  void _accept(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      _fail(SpeechInputFailure.noSpeech);
      return;
    }
    _endSession();
    state = SpeechInputState(
      result: SpeechInputResult(id: ++_resultCount, text: trimmed),
    );
  }

  // 認識を終えて失敗として扱う。認識した内容は個人の発話のためログに出さない
  void _fail(SpeechInputFailure failure, {Object? error}) {
    _endSession();
    LoggerService.warn('音声入力に失敗しました: ${failure.name}', error);
    state = SpeechInputState(status: SpeechInputStatus.error, failure: failure);
  }

  // 現在の認識を終える。以後、この認識のイベント・タイマーは破棄される
  void _endSession() {
    _session++;
    _subscription?.cancel();
    _subscription = null;
    _finalizeTimer?.cancel();
    _finalizeTimer = null;
  }

  bool _isStale(int session) => session != _session;

  void _cancelInput() {
    unawaited(_cancelInputSafely());
  }

  Future<void> _cancelInputSafely() async {
    try {
      await _input.cancel();
    } catch (error) {
      LoggerService.warn('音声入力の取消に失敗しました', error);
    }
  }
}

/// 音声認識の実装を提供するProvider（端末の音声認識）
///
/// 認識方式を差し替えるとき・テストでは、ここを override する。
final speechInputProvider = Provider<SpeechInput>((ref) => SpeechToTextInput());

/// 音声入力の状態を管理するProvider
///
/// 画面を離れて監視されなくなったら破棄する（マイクを開いたまま残さないため）。
final speechInputNotifierProvider =
    NotifierProvider.autoDispose<SpeechInputNotifier, SpeechInputState>(SpeechInputNotifier.new);
