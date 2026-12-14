import 'dart:async';

import 'package:testingapp/services/mobile_order_pay/conversational_order/speech_input.dart';

/// 認識イベントを手元から流せる音声入力（実際の音声認識を呼ばない）
class FakeSpeechInput implements SpeechInput {
  SpeechInputAvailability availability = SpeechInputAvailability.available;

  /// 設定すると、この Completer が完了するまで initialize が待つ
  Completer<SpeechInputAvailability>? initializeGate;
  Exception? initializeError;
  Exception? stopError;

  int initializeCount = 0;
  int listenCount = 0;
  int stopCount = 0;
  int cancelCount = 0;
  String? lastLocaleId;
  StreamController<SpeechInputEvent>? controller;

  @override
  Future<SpeechInputAvailability> initialize() async {
    initializeCount++;
    final error = initializeError;
    if (error != null) {
      throw error;
    }
    return initializeGate?.future ?? availability;
  }

  @override
  Stream<SpeechInputEvent> listen({required String localeId}) {
    listenCount++;
    lastLocaleId = localeId;
    controller = StreamController<SpeechInputEvent>.broadcast(sync: true);
    return controller!.stream;
  }

  @override
  Future<void> stop() async {
    stopCount++;
    final error = stopError;
    if (error != null) {
      throw error;
    }
  }

  @override
  Future<void> cancel() async {
    cancelCount++;
  }

  void emit(SpeechInputEvent event) => controller!.add(event);

  Future<void> closeStream() => controller!.close();
}
