import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/speech_input.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/speech_to_text_input.dart';

class _MockSpeechToText extends Mock implements SpeechToText {}

SpeechRecognitionResult _result(String words, {required bool isFinal}) {
  return SpeechRecognitionResult.init([
    SpeechRecognitionWords(words, null, 0.9),
  ], isFinal ? ResultType.finalResult : ResultType.partial);
}

void main() {
  late _MockSpeechToText speech;
  late SpeechToTextInput input;

  // initialize / listen に渡されたコールバック（プラグインからの通知を再現するために保持する）
  late SpeechErrorListener onError;
  late SpeechStatusListener onStatus;
  late SpeechResultListener onResult;
  late SpeechListenOptions listenOptions;

  setUpAll(() {
    registerFallbackValue(SpeechListenOptions());
  });

  setUp(() {
    speech = _MockSpeechToText();
    input = SpeechToTextInput(speech: speech);

    when(
      () => speech.initialize(
        onError: any(named: 'onError'),
        onStatus: any(named: 'onStatus'),
      ),
    ).thenAnswer((invocation) async {
      onError = invocation.namedArguments[#onError] as SpeechErrorListener;
      onStatus = invocation.namedArguments[#onStatus] as SpeechStatusListener;
      return true;
    });
    when(
      () => speech.listen(
        onResult: any(named: 'onResult'),
        listenOptions: any(named: 'listenOptions'),
      ),
    ).thenAnswer((invocation) async {
      onResult = invocation.namedArguments[#onResult] as SpeechResultListener;
      listenOptions = invocation.namedArguments[#listenOptions] as SpeechListenOptions;
    });
    when(() => speech.stop()).thenAnswer((_) async {});
    when(() => speech.cancel()).thenAnswer((_) async {});
  });

  // 認識を始め、受け取ったイベントを貯めるリストを返す（プラグインへの listen 呼び出しまで進める）
  Future<List<Object>> startListening() async {
    await input.initialize();
    final received = <Object>[];
    input.listen(localeId: 'ja-JP').listen(received.add, onError: received.add);
    await pumpEventQueue();
    return received;
  }

  group('initialize', () {
    test('初期化に成功すれば利用できること', () async {
      expect(await input.initialize(), SpeechInputAvailability.available);
    });

    test('初期化に失敗し、権限も無ければ権限拒否になること', () async {
      when(
        () => speech.initialize(
          onError: any(named: 'onError'),
          onStatus: any(named: 'onStatus'),
        ),
      ).thenAnswer((_) async => false);
      when(() => speech.hasPermission).thenAnswer((_) async => false);

      expect(await input.initialize(), SpeechInputAvailability.permissionDenied);
    });

    test('初期化に失敗したが権限はあるなら、端末の問題として利用不可になること', () async {
      when(
        () => speech.initialize(
          onError: any(named: 'onError'),
          onStatus: any(named: 'onStatus'),
        ),
      ).thenAnswer((_) async => false);
      when(() => speech.hasPermission).thenAnswer((_) async => true);

      expect(await input.initialize(), SpeechInputAvailability.unavailable);
    });
  });

  group('listen', () {
    test('指定した言語で、無言の許容時間と最長時間を付けて認識を始めること', () async {
      await startListening();

      expect(listenOptions.localeId, 'ja-JP');
      expect(listenOptions.pauseFor, SpeechToTextInput.pauseFor);
      expect(listenOptions.listenFor, SpeechToTextInput.listenFor);
    });

    test('途中の認識は途中の結果、確定した認識は確定結果として流すこと', () async {
      final received = await startListening();

      onResult(_result('アイスラテ', isFinal: false));
      onResult(_result('アイスラテをトールで', isFinal: true));
      await pumpEventQueue();

      expect(received, hasLength(2));
      expect((received[0] as SpeechPartialResult).text, 'アイスラテ');
      expect((received[1] as SpeechFinalResult).text, 'アイスラテをトールで');
    });

    test('確定結果のあとの done で、流れを閉じること', () async {
      final done = Completer<void>();
      await input.initialize();
      input.listen(localeId: 'ja-JP').listen((_) {}, onDone: done.complete);
      await pumpEventQueue();

      onResult(_result('ホットで', isFinal: true));
      onStatus(SpeechToText.doneStatus);

      await done.future.timeout(const Duration(seconds: 1));
    });

    test('done 以外の状態通知では、流れを閉じないこと', () async {
      final received = await startListening();

      onStatus(SpeechToText.listeningStatus);
      onStatus(SpeechToText.notListeningStatus);
      onResult(_result('2つ', isFinal: true));
      await pumpEventQueue();

      expect(received, hasLength(1));
    });

    test('プラグインのエラーを失敗として流し、流れを閉じること', () async {
      final done = Completer<void>();
      final received = <Object>[];
      await input.initialize();
      input.listen(localeId: 'ja-JP').listen(received.add, onDone: done.complete);
      await pumpEventQueue();

      onError(SpeechRecognitionError('error_no_match', true));

      await done.future.timeout(const Duration(seconds: 1));
      expect((received.single as SpeechInputFailed).failure, SpeechInputFailure.noSpeech);
    });

    test('認識を始められなかったら、流れをエラーで終えること', () async {
      when(
        () => speech.listen(
          onResult: any(named: 'onResult'),
          listenOptions: any(named: 'listenOptions'),
        ),
      ).thenThrow(StateError('listen failed'));
      await input.initialize();
      final received = <Object>[];

      input.listen(localeId: 'ja-JP').listen(received.add, onError: received.add);
      await pumpEventQueue();

      expect(received.single, isA<StateError>());
    });

    test('取り消すとプラグインの認識を打ち切り、流れを閉じること', () async {
      final done = Completer<void>();
      await input.initialize();
      input.listen(localeId: 'ja-JP').listen((_) {}, onDone: done.complete);
      await pumpEventQueue();

      await input.cancel();

      verify(() => speech.cancel()).called(1);
      await done.future.timeout(const Duration(seconds: 1));
    });

    test('停止はプラグインの停止に委ねること', () async {
      await input.stop();

      verify(() => speech.stop()).called(1);
    });
  });

  group('failureFor', () {
    test('無音・認識できなかった場合は noSpeech になること', () {
      expect(SpeechToTextInput.failureFor('error_no_match'), SpeechInputFailure.noSpeech);
      expect(SpeechToTextInput.failureFor('error_speech_timeout'), SpeechInputFailure.noSpeech);
    });

    test('通信に関するエラーは network になること', () {
      for (final message in [
        'error_network',
        'error_network_timeout',
        'error_server',
        'error_server_disconnected',
      ]) {
        expect(SpeechToTextInput.failureFor(message), SpeechInputFailure.network, reason: message);
      }
    });

    test('権限・言語・音声まわりのエラーを対応する種類に変換すること', () {
      expect(SpeechToTextInput.failureFor('error_permission'), SpeechInputFailure.permissionDenied);
      expect(
        SpeechToTextInput.failureFor('error_language_not_supported'),
        SpeechInputFailure.unavailable,
      );
      expect(
        SpeechToTextInput.failureFor('error_language_unavailable'),
        SpeechInputFailure.unavailable,
      );
      expect(SpeechToTextInput.failureFor('error_audio_error'), SpeechInputFailure.interrupted);
      expect(SpeechToTextInput.failureFor('error_client'), SpeechInputFailure.interrupted);
    });

    test('未知のエラーは unknown になること', () {
      expect(SpeechToTextInput.failureFor('error_busy'), SpeechInputFailure.unknown);
      expect(SpeechToTextInput.failureFor('error_unknown (13)'), SpeechInputFailure.unknown);
    });
  });
}
