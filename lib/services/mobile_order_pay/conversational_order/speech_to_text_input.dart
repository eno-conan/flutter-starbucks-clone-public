import 'dart:async';

import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'speech_input.dart';

/// 端末の音声認識（`speech_to_text` プラグイン）を使う [SpeechInput] の実装
///
/// Android は端末の認識サービス（Google の音声入力など）、iOS は Speech framework を使う。
/// 生の音声は扱わず、認識された文字列だけを流す。
///
/// プラグインは1アプリに1インスタンスで使う前提（`SpeechToText()` は共有のインスタンス）。
class SpeechToTextInput implements SpeechInput {
  SpeechToTextInput({SpeechToText? speech}) : _speech = speech ?? SpeechToText();

  /// 無言が続いたときに認識を終えるまでの時間
  ///
  /// Android は端末の既定だと短い間（ためらい）でも終わりやすいため、少し長めにする。
  /// 実機の評価で調整する。
  static const Duration pauseFor = Duration(seconds: 3);

  /// 1回の認識の最長時間
  static const Duration listenFor = Duration(seconds: 30);

  final SpeechToText _speech;

  // いま認識結果を流している先。プラグインの通知はここへ振り分ける
  StreamController<SpeechInputEvent>? _controller;

  @override
  Future<SpeechInputAvailability> initialize() async {
    final available = await _speech.initialize(onError: _onError, onStatus: _onStatus);
    if (available) {
      return SpeechInputAvailability.available;
    }
    // 初期化に失敗する最も多い理由は権限の拒否。許可されているのに失敗したなら端末側の問題
    return await _speech.hasPermission
        ? SpeechInputAvailability.unavailable
        : SpeechInputAvailability.permissionDenied;
  }

  @override
  Stream<SpeechInputEvent> listen({required String localeId}) {
    // 前の認識の流れが残っていれば閉じる（以後の通知は新しい認識へ振り分ける）
    unawaited(_controller?.close());
    final controller = StreamController<SpeechInputEvent>();
    _controller = controller;
    unawaited(_startListening(controller, localeId));
    return controller.stream;
  }

  Future<void> _startListening(
    StreamController<SpeechInputEvent> controller,
    String localeId,
  ) async {
    try {
      await _speech.listen(
        onResult: (result) => _onResult(controller, result),
        listenOptions: SpeechListenOptions(
          localeId: localeId,
          pauseFor: pauseFor,
          listenFor: listenFor,
        ),
      );
    } catch (error, stackTrace) {
      if (!controller.isClosed) {
        controller.addError(error, stackTrace);
        await _close(controller);
      }
    }
  }

  @override
  Future<void> stop() => _speech.stop();

  @override
  Future<void> cancel() async {
    final controller = _controller;
    await _speech.cancel();
    if (controller != null) {
      await _close(controller);
    }
  }

  void _onResult(StreamController<SpeechInputEvent> controller, SpeechRecognitionResult result) {
    if (controller.isClosed) {
      return;
    }
    controller.add(
      result.finalResult
          ? SpeechFinalResult(result.recognizedWords)
          : SpeechPartialResult(result.recognizedWords),
    );
  }

  void _onError(SpeechRecognitionError error) {
    final controller = _controller;
    if (controller == null || controller.isClosed) {
      return;
    }
    controller.add(SpeechInputFailed(failureFor(error.errorMsg)));
    unawaited(_close(controller));
  }

  // `done` は、確定結果をすべて渡し終えたあとにだけ通知される
  void _onStatus(String status) {
    if (status != SpeechToText.doneStatus) {
      return;
    }
    final controller = _controller;
    if (controller != null) {
      unawaited(_close(controller));
    }
  }

  Future<void> _close(StreamController<SpeechInputEvent> controller) {
    if (identical(_controller, controller)) {
      _controller = null;
    }
    return controller.isClosed ? Future<void>.value() : controller.close();
  }

  /// プラグインのエラー文字列（Android の `SpeechRecognizer` のエラーに対応）を、失敗の種類へ変換する
  static SpeechInputFailure failureFor(String errorMsg) {
    return switch (errorMsg) {
      'error_no_match' || 'error_speech_timeout' => SpeechInputFailure.noSpeech,
      'error_network' ||
      'error_network_timeout' ||
      'error_server' ||
      'error_server_disconnected' => SpeechInputFailure.network,
      'error_permission' => SpeechInputFailure.permissionDenied,
      'error_language_not_supported' ||
      'error_language_unavailable' => SpeechInputFailure.unavailable,
      'error_audio_error' || 'error_client' => SpeechInputFailure.interrupted,
      _ => SpeechInputFailure.unknown,
    };
  }
}
