import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/provider/speech_input_provider.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/speech_input.dart';

import '../helpers/fake_speech_input.dart';

ProviderContainer _container(FakeSpeechInput input, {Duration? finalizeTimeout}) {
  final container = ProviderContainer(
    overrides: [
      speechInputProvider.overrideWithValue(input),
      if (finalizeTimeout != null)
        speechInputNotifierProvider.overrideWith(
          () => SpeechInputNotifier(finalizeTimeout: finalizeTimeout),
        ),
    ],
  );
  addTearDown(container.dispose);
  // autoDispose のため、テスト中は購読して保持する
  container.listen(speechInputNotifierProvider, (_, _) {});
  return container;
}

void main() {
  late FakeSpeechInput input;

  setUp(() {
    input = FakeSpeechInput();
  });

  group('認識の開始と結果', () {
    test('初期状態は待機中で、結果も失敗も持たない', () {
      final state = _container(input).read(speechInputNotifierProvider);

      expect(state.status, SpeechInputStatus.idle);
      expect(state.partialText, '');
      expect(state.result, isNull);
      expect(state.failure, isNull);
    });

    test('開始すると日本語で聞き取り中になる', () async {
      final container = _container(input);

      await container.read(speechInputNotifierProvider.notifier).startListening();

      expect(container.read(speechInputNotifierProvider).status, SpeechInputStatus.listening);
      expect(input.lastLocaleId, 'ja-JP');
    });

    test('途中の文字列は表示用に持つだけで、結果にはしない', () async {
      final container = _container(input);
      await container.read(speechInputNotifierProvider.notifier).startListening();

      input.emit(const SpeechPartialResult('アイスラテを'));

      final state = container.read(speechInputNotifierProvider);
      expect(state.status, SpeechInputStatus.listening);
      expect(state.partialText, 'アイスラテを');
      expect(state.result, isNull);
    });

    test('確定結果を前後の空白を除いて結果にし、待機に戻る', () async {
      final container = _container(input);
      await container.read(speechInputNotifierProvider.notifier).startListening();

      input.emit(const SpeechPartialResult('アイスラテ'));
      input.emit(const SpeechFinalResult(' アイスラテをトールで '));

      final state = container.read(speechInputNotifierProvider);
      expect(state.status, SpeechInputStatus.idle);
      expect(state.partialText, '');
      expect(state.result?.text, 'アイスラテをトールで');
      expect(state.result?.id, 1);
    });

    test('次の認識を始めると前の結果は消え、結果の番号は増える', () async {
      final container = _container(input);
      final notifier = container.read(speechInputNotifierProvider.notifier);
      await notifier.startListening();
      input.emit(const SpeechFinalResult('駅前で'));

      await notifier.startListening();
      expect(container.read(speechInputNotifierProvider).result, isNull);
      input.emit(const SpeechFinalResult('2つ'));

      final result = container.read(speechInputNotifierProvider).result;
      expect(result?.text, '2つ');
      expect(result?.id, 2);
    });
  });

  group('重複の防止', () {
    test('同じ確定結果が重ねて届いても結果は1回だけ', () async {
      final container = _container(input);
      final seen = <int>[];
      container.listen(speechInputNotifierProvider.select((s) => s.result), (_, result) {
        if (result != null) {
          seen.add(result.id);
        }
      });
      await container.read(speechInputNotifierProvider.notifier).startListening();

      input.emit(const SpeechFinalResult('ホットで'));
      input.emit(const SpeechFinalResult('ホットで'));
      await pumpEventQueue();

      expect(seen, [1]);
      expect(container.read(speechInputNotifierProvider).result?.text, 'ホットで');
    });

    test('認識中・準備中に開始を重ねても、認識は1つだけ', () async {
      final container = _container(input);
      final notifier = container.read(speechInputNotifierProvider.notifier);
      input.initializeGate = Completer<SpeechInputAvailability>();

      final first = notifier.startListening();
      await notifier.startListening(); // 準備中の二重タップ
      input.initializeGate!.complete(SpeechInputAvailability.available);
      await first;
      await notifier.startListening(); // 聞き取り中の二重タップ

      expect(input.initializeCount, 1);
      expect(input.listenCount, 1);
    });
  });

  group('取消', () {
    test('取り消すと結果を捨てて待機に戻り、認識を打ち切る', () async {
      final container = _container(input);
      final notifier = container.read(speechInputNotifierProvider.notifier);
      await notifier.startListening();
      input.emit(const SpeechPartialResult('アイス'));

      await notifier.cancel();

      final state = container.read(speechInputNotifierProvider);
      expect(state.status, SpeechInputStatus.idle);
      expect(state.partialText, '');
      expect(state.result, isNull);
      expect(input.cancelCount, 1);
    });

    test('取消のあとに遅れて届いた確定結果は破棄する', () async {
      final container = _container(input);
      final notifier = container.read(speechInputNotifierProvider.notifier);
      await notifier.startListening();
      final stale = input.controller!;

      await notifier.cancel();
      stale.add(const SpeechFinalResult('遅れて届いた発話'));
      await pumpEventQueue();

      final state = container.read(speechInputNotifierProvider);
      expect(state.status, SpeechInputStatus.idle);
      expect(state.result, isNull);
    });

    test('準備中に取り消すと、あとから利用可否が返っても認識を始めない', () async {
      final container = _container(input);
      final notifier = container.read(speechInputNotifierProvider.notifier);
      input.initializeGate = Completer<SpeechInputAvailability>();

      final start = notifier.startListening();
      await notifier.cancel();
      input.initializeGate!.complete(SpeechInputAvailability.available);
      await start;

      expect(container.read(speechInputNotifierProvider).status, SpeechInputStatus.idle);
      expect(input.listenCount, 0);
    });

    test('失敗の表示は取消で消える', () async {
      final container = _container(input);
      final notifier = container.read(speechInputNotifierProvider.notifier);
      input.availability = SpeechInputAvailability.permissionDenied;
      await notifier.startListening();
      expect(container.read(speechInputNotifierProvider).status, SpeechInputStatus.error);

      await notifier.cancel();

      final state = container.read(speechInputNotifierProvider);
      expect(state.status, SpeechInputStatus.idle);
      expect(state.failure, isNull);
    });
  });

  group('失敗', () {
    test('権限が拒否されていると、認識を始めずに権限拒否の状態になる', () async {
      final container = _container(input);
      input.availability = SpeechInputAvailability.permissionDenied;

      await container.read(speechInputNotifierProvider.notifier).startListening();

      final state = container.read(speechInputNotifierProvider);
      expect(state.status, SpeechInputStatus.error);
      expect(state.failure, SpeechInputFailure.permissionDenied);
      expect(input.listenCount, 0);
    });

    test('端末が対応していないと、利用不可の状態になる', () async {
      final container = _container(input);
      input.availability = SpeechInputAvailability.unavailable;

      await container.read(speechInputNotifierProvider.notifier).startListening();

      expect(container.read(speechInputNotifierProvider).failure, SpeechInputFailure.unavailable);
    });

    test('音声認識を提供しない実装（UnsupportedSpeechInput）では利用不可になる', () async {
      final container = ProviderContainer(
        overrides: [speechInputProvider.overrideWithValue(const UnsupportedSpeechInput())],
      );
      addTearDown(container.dispose);
      container.listen(speechInputNotifierProvider, (_, _) {});

      await container.read(speechInputNotifierProvider.notifier).startListening();

      expect(container.read(speechInputNotifierProvider).failure, SpeechInputFailure.unavailable);
    });

    test('初期化が例外を投げても、不明な失敗として待機に戻れる', () async {
      final container = _container(input);
      input.initializeError = Exception('init failed');
      final notifier = container.read(speechInputNotifierProvider.notifier);

      await notifier.startListening();

      expect(container.read(speechInputNotifierProvider).failure, SpeechInputFailure.unknown);

      input.initializeError = null;
      await notifier.startListening();
      expect(container.read(speechInputNotifierProvider).status, SpeechInputStatus.listening);
    });

    test('失敗の通知は理由を保持し、認識を終える', () async {
      final container = _container(input);
      await container.read(speechInputNotifierProvider.notifier).startListening();
      input.emit(const SpeechPartialResult('アイ'));

      input.emit(const SpeechInputFailed(SpeechInputFailure.network));

      final state = container.read(speechInputNotifierProvider);
      expect(state.status, SpeechInputStatus.error);
      expect(state.failure, SpeechInputFailure.network);
      expect(state.result, isNull);
    });

    test('空の確定結果は、無音として失敗にする', () async {
      final container = _container(input);
      await container.read(speechInputNotifierProvider.notifier).startListening();

      input.emit(const SpeechFinalResult('  '));

      final state = container.read(speechInputNotifierProvider);
      expect(state.failure, SpeechInputFailure.noSpeech);
      expect(state.result, isNull);
    });

    test('認識イベントの流れがエラーで終わっても、不明な失敗として扱う', () async {
      final container = _container(input);
      await container.read(speechInputNotifierProvider.notifier).startListening();

      input.controller!.addError(StateError('stream error'));

      expect(container.read(speechInputNotifierProvider).failure, SpeechInputFailure.unknown);
    });

    test('確定結果なしで終わったとき、途中の文字列があればそれを結果にする', () async {
      final container = _container(input);
      await container.read(speechInputNotifierProvider.notifier).startListening();
      input.emit(const SpeechPartialResult('ホットで'));

      await input.closeStream();

      final state = container.read(speechInputNotifierProvider);
      expect(state.status, SpeechInputStatus.idle);
      expect(state.result?.text, 'ホットで');
    });

    test('確定結果も途中の文字列もなく終わったら、無音として失敗にする', () async {
      final container = _container(input);
      await container.read(speechInputNotifierProvider.notifier).startListening();

      await input.closeStream();

      expect(container.read(speechInputNotifierProvider).failure, SpeechInputFailure.noSpeech);
    });
  });

  group('停止と確定結果の待機', () {
    test('停止すると確定結果を待つ状態になり、届いた結果が採用される', () async {
      final container = _container(input);
      final notifier = container.read(speechInputNotifierProvider.notifier);
      await notifier.startListening();
      input.emit(const SpeechPartialResult('トール'));

      await notifier.stopListening();
      expect(container.read(speechInputNotifierProvider).status, SpeechInputStatus.processing);
      expect(container.read(speechInputNotifierProvider).partialText, 'トール');

      input.emit(const SpeechFinalResult('トールで'));

      expect(container.read(speechInputNotifierProvider).result?.text, 'トールで');
      expect(input.stopCount, 1);
    });

    test('聞き取り中でなければ停止は何もしない', () async {
      final container = _container(input);

      await container.read(speechInputNotifierProvider.notifier).stopListening();

      expect(input.stopCount, 0);
      expect(container.read(speechInputNotifierProvider).status, SpeechInputStatus.idle);
    });

    test('確定結果が遅れたら、途中の文字列を結果にして認識を打ち切る', () async {
      final container = _container(input, finalizeTimeout: const Duration(milliseconds: 20));
      final notifier = container.read(speechInputNotifierProvider.notifier);
      await notifier.startListening();
      input.emit(const SpeechPartialResult('2つ'));
      await notifier.stopListening();

      await Future<void>.delayed(const Duration(milliseconds: 60));

      final state = container.read(speechInputNotifierProvider);
      expect(state.status, SpeechInputStatus.idle);
      expect(state.result?.text, '2つ');
      expect(input.cancelCount, 1);
    });

    test('確定結果が遅れ、途中の文字列もなければ、時間切れの失敗になる', () async {
      final container = _container(input, finalizeTimeout: const Duration(milliseconds: 20));
      final notifier = container.read(speechInputNotifierProvider.notifier);
      await notifier.startListening();
      await notifier.stopListening();

      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(container.read(speechInputNotifierProvider).failure, SpeechInputFailure.timeout);
    });

    test('時間切れのあとに届いた確定結果は破棄する', () async {
      final container = _container(input, finalizeTimeout: const Duration(milliseconds: 20));
      final notifier = container.read(speechInputNotifierProvider.notifier);
      await notifier.startListening();
      final stale = input.controller!;
      await notifier.stopListening();
      await Future<void>.delayed(const Duration(milliseconds: 60));

      stale.add(const SpeechFinalResult('遅れて届いた発話'));
      await pumpEventQueue();

      final state = container.read(speechInputNotifierProvider);
      expect(state.failure, SpeechInputFailure.timeout);
      expect(state.result, isNull);
    });

    test('結果が先に届けば、時間切れの処理は動かない', () async {
      final container = _container(input, finalizeTimeout: const Duration(milliseconds: 20));
      final notifier = container.read(speechInputNotifierProvider.notifier);
      await notifier.startListening();
      await notifier.stopListening();
      input.emit(const SpeechFinalResult('駅前で'));

      await Future<void>.delayed(const Duration(milliseconds: 60));

      final state = container.read(speechInputNotifierProvider);
      expect(state.result?.text, '駅前で');
      expect(state.result?.id, 1);
      expect(input.cancelCount, 0);
    });

    test('停止が例外を投げたら、不明な失敗として扱う', () async {
      final container = _container(input);
      final notifier = container.read(speechInputNotifierProvider.notifier);
      await notifier.startListening();
      input.stopError = Exception('stop failed');

      await notifier.stopListening();

      expect(container.read(speechInputNotifierProvider).failure, SpeechInputFailure.unknown);
    });
  });

  group('後始末', () {
    test('監視されなくなって破棄されると、認識を打ち切る', () async {
      final container = ProviderContainer(
        overrides: [speechInputProvider.overrideWithValue(input)],
      );
      addTearDown(container.dispose);
      final subscription = container.listen(speechInputNotifierProvider, (_, _) {});
      await container.read(speechInputNotifierProvider.notifier).startListening();

      subscription.close();
      await pumpEventQueue();

      expect(input.cancelCount, 1);
    });
  });
}
