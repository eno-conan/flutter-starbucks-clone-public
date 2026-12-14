import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/core/models/conversational_order.dart';
import 'package:testingapp/provider/conversational_order_provider.dart';
import 'package:testingapp/provider/speech_input_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/conversational_order.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/speech_input.dart';

import '../../../../helpers/fake_speech_input.dart';
import '../../../../helpers/tier1_screen.dart';

/// チャットで注文する画面の音声入力（マイクボタン・聞き取り表示・認識結果の入力欄への反映）。
///
/// 音声は「確定テキストを入力欄へ流す入力アダプター」。認識結果は入力欄に入るだけで、
/// 送信（注文の下書きの更新）は利用者が編集・確認してから行う。

// 用意した状態を返し、送信された発話を記録する（発話解釈・店舗やカタログの取得は行わない）
class _RecordingNotifier extends ConversationalOrderNotifier {
  _RecordingNotifier({this.isProcessing = false});

  final bool isProcessing;
  final List<String> sent = [];

  @override
  ConversationalOrderState build() {
    return ConversationalOrderState(
      messages: const [ConversationMessage(role: ConversationRole.assistant, text: 'ご注文を伺います。')],
      isProcessing: isProcessing,
    );
  }

  @override
  Future<bool> send(String text) async {
    sent.add(text);
    return true;
  }
}

void main() {
  late FakeSpeechInput speech;
  late _RecordingNotifier notifier;

  Future<void> pumpChat(WidgetTester tester, {bool orderProcessing = false}) async {
    speech = FakeSpeechInput();
    notifier = _RecordingNotifier(isProcessing: orderProcessing);
    await pumpScreen(
      tester,
      const MobileOrderConversationalOrder(),
      overrides: [
        conversationalOrderProvider.overrideWith(() => notifier),
        speechInputProvider.overrideWithValue(speech),
      ],
    );
    await tester.pump();
  }

  final micButton = find.byTooltip('音声で入力');
  final inputField = find.byType(TextField);

  Future<void> tapMic(WidgetTester tester) async {
    await tester.tap(micButton);
    await tester.pump();
    await tester.pump();
  }

  String inputText(WidgetTester tester) => tester.widget<TextField>(inputField).controller!.text;

  group('マイクボタン', () {
    testWidgets('入力欄の横にマイクボタンが表示されること', (tester) async {
      await pumpChat(tester);

      expect(micButton, findsOneWidget);
      expect(inputField, findsOneWidget);
    });

    testWidgets('注文の処理中はマイクボタンを押せないこと', (tester) async {
      await pumpChat(tester, orderProcessing: true);

      expect(
        tester.widget<IconButton>(find.widgetWithIcon(IconButton, Icons.mic)).onPressed,
        isNull,
      );
    });
  });

  group('聞き取り', () {
    testWidgets('マイクボタンを押すと入力欄が聞き取り表示に替わり、途中の認識文字列が表示されること', (tester) async {
      await pumpChat(tester);

      await tapMic(tester);

      expect(find.text('話してください…'), findsOneWidget);
      expect(inputField, findsNothing);

      speech.emit(const SpeechPartialResult('アイスラテを'));
      await tester.pump();

      expect(find.text('アイスラテを'), findsOneWidget);
    });

    testWidgets('認識結果は入力欄に入るだけで、送信されないこと', (tester) async {
      await pumpChat(tester);
      await tapMic(tester);

      speech.emit(const SpeechFinalResult('アイスラテをトールで'));
      await tester.pump();

      expect(inputField, findsOneWidget);
      expect(inputText(tester), 'アイスラテをトールで');
      expect(notifier.sent, isEmpty);
    });

    testWidgets('入力欄に文字があるときは、その後ろに認識結果が続くこと', (tester) async {
      await pumpChat(tester);
      await tester.enterText(inputField, 'アイスラテ');
      await tapMic(tester);

      speech.emit(const SpeechFinalResult('をトールで'));
      await tester.pump();

      expect(inputText(tester), 'アイスラテをトールで');
    });

    testWidgets('認識結果が最大文字数を超えるときは、入力欄の上限で切ること', (tester) async {
      await pumpChat(tester);
      await tapMic(tester);

      speech.emit(SpeechFinalResult('あ' * 250));
      await tester.pump();

      expect(inputText(tester), hasLength(200));
    });

    testWidgets('話し終えたを押すと、確定結果を待つ表示になり、届いた結果が入力欄に入ること', (tester) async {
      await pumpChat(tester);
      await tapMic(tester);

      await tester.tap(find.byTooltip('話し終えた'));
      await tester.pump();

      expect(speech.stopCount, 1);
      expect(find.text('認識しています…'), findsOneWidget);

      speech.emit(const SpeechFinalResult('駅前で'));
      await tester.pump();

      expect(inputText(tester), '駅前で');
    });

    testWidgets('取消を押すと、認識を捨てて入力欄に戻ること', (tester) async {
      await pumpChat(tester);
      await tapMic(tester);
      speech.emit(const SpeechPartialResult('アイス'));
      await tester.pump();

      await tester.tap(find.byTooltip('音声入力をやめる'));
      await tester.pump();

      expect(inputField, findsOneWidget);
      expect(inputText(tester), isEmpty);
      expect(speech.cancelCount, 1);
    });
  });

  group('失敗', () {
    testWidgets('無音だったときは案内を出し、入力欄に戻れること', (tester) async {
      await pumpChat(tester);
      await tapMic(tester);

      speech.emit(const SpeechInputFailed(SpeechInputFailure.noSpeech));
      await tester.pump();

      expect(find.text('音声を聞き取れませんでした。もう一度話すか、文字で入力してください。'), findsOneWidget);
      expect(inputField, findsOneWidget);
    });

    testWidgets('端末が音声入力に対応していないときは案内を出すこと', (tester) async {
      await pumpChat(tester);
      speech.availability = SpeechInputAvailability.unavailable;

      await tapMic(tester);

      expect(find.text('この端末では音声入力を使えません。文字で入力してください。'), findsOneWidget);
    });

    testWidgets('権限が拒否されているときは、設定を開く案内のダイアログを出すこと', (tester) async {
      await pumpChat(tester);
      speech.availability = SpeechInputAvailability.permissionDenied;

      await tapMic(tester);
      await tester.pumpAndSettle();

      expect(find.text('マイクの使用が許可されていません'), findsOneWidget);
      expect(find.text('設定を開く'), findsOneWidget);

      await tester.tap(find.text('キャンセル'));
      await tester.pumpAndSettle();

      expect(find.text('マイクの使用が許可されていません'), findsNothing);
      expect(inputField, findsOneWidget);
    });
  });

  group('画面の状態', () {
    testWidgets('アプリが裏に回ったら、聞き取り中の音声入力を打ち切ること', (tester) async {
      await pumpChat(tester);
      await tapMic(tester);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(speech.cancelCount, 1);

      // 裏に回っている間は描画が止まるため、表側に戻してから画面を確認する
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();

      expect(inputField, findsOneWidget);
    });

    testWidgets('画面を閉じると、聞き取り中の音声入力を打ち切ること', (tester) async {
      await pumpChat(tester);
      await tapMic(tester);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();

      expect(speech.cancelCount, greaterThanOrEqualTo(1));
    });
  });
}
