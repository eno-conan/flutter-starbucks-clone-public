import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/constants/order_type.dart';
import 'package:testingapp/core/models/conversational_order.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/order_assistant_gateway.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/order_draft_resolver.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/stub_order_assistant_gateway.dart';

void main() {
  const gateway = StubOrderAssistantGateway();
  const context = OrderAssistantContext(
    draft: OrderDraft(),
    productNames: ['カフェラテ', '抹茶', '抹茶ラテ', 'ロイヤルミルクティー', 'アメリカーノ'],
    storeNames: ['東京新宿店', '仙台駅前店', '大阪駅前店'],
  );

  Future<OrderInterpretation> interpret(String text) =>
      gateway.interpret(text: text, context: context);

  Future<OrderPatchProposal> propose(String text) async => (await interpret(text)).proposal;

  group('StubOrderAssistantGateway', () {
    test('商品・温度・サイズ・数量・店舗・利用方法をまとめて読み取ること', () async {
      final interpretation = await interpret('新宿店でアイスのカフェラテをトールで2つ、持ち帰りで');

      final proposal = interpretation.proposal;
      expect(interpretation.intent, OrderIntent.order);
      expect(interpretation.reply, isNull);
      expect(proposal.productQuery, 'カフェラテ');
      expect(proposal.temperature, TemperatureHint.ice);
      expect(proposal.sizeName, 'Tall');
      expect(proposal.quantity, 2);
      expect(proposal.storeQuery, '新宿');
      expect(proposal.usage, OrderType.toGo);
      expect(proposal.unsupportedRequests, isEmpty);
    });

    test('商品名に完全一致しない場合は汎用語を候補として返すこと', () async {
      final proposal = await propose('アイスラテをトールで');

      expect(proposal.productQuery, 'ラテ');
      expect(proposal.temperature, TemperatureHint.ice);
      expect(proposal.sizeName, 'Tall');
    });

    test('長い商品名を優先すること（抹茶ラテを抹茶と誤認しない）', () async {
      final proposal = await propose('抹茶ラテ');

      expect(proposal.productQuery, '抹茶ラテ');
    });

    test('商品名に含まれる語を未対応指定として扱わないこと', () async {
      final proposal = await propose('ロイヤルミルクティーをホットで');

      expect(proposal.productQuery, 'ロイヤルミルクティー');
      expect(proposal.temperature, TemperatureHint.hot);
      expect(proposal.unsupportedRequests, isEmpty);
    });

    test('未対応のカスタマイズを黙って落とさず返すこと', () async {
      final proposal = await propose('カフェラテ、ミルク多めでシロップ追加');

      expect(proposal.unsupportedRequests, containsAll(['ミルクの変更', 'シロップの追加・変更']));
    });

    test('店舗名の一部（駅前）を店舗候補として返すこと', () async {
      final proposal = await propose('駅前で、ふたつ。やっぱりホット');

      expect(proposal.storeQuery, '駅前');
      expect(proposal.quantity, 2);
      expect(proposal.temperature, TemperatureHint.hot);
    });

    test('全角数字の数量を読み取ること', () async {
      final proposal = await propose('３杯');

      expect(proposal.quantity, 3);
    });

    test('選択肢の文言（サイズ・利用方法）を読み取ること', () async {
      expect((await propose('GG')).sizeName, 'GG');
      expect((await propose('店内')).usage, OrderType.insideStore);
      expect((await propose('お持ち帰り')).usage, OrderType.toGo);
    });

    test('相対的なサイズの語（一番小さい・一番大きい）を最小・最大として読み取ること', () async {
      for (final text in ['一番小さいので', 'いちばん小さいで', '最小サイズで', '小さいの', '小さい方で']) {
        final interpretation = await interpret(text);
        expect(interpretation.intent, OrderIntent.order, reason: text);
        expect(interpretation.proposal.sizeName, OrderDraftResolver.smallestSize, reason: text);
      }
      for (final text in ['一番大きいの', 'いちばん大きいで', '最大サイズで', '大きいので', '大きいほうで']) {
        final interpretation = await interpret(text);
        expect(interpretation.intent, OrderIntent.order, reason: text);
        expect(interpretation.proposal.sizeName, OrderDraftResolver.largestSize, reason: text);
      }
    });

    test('相対的なサイズの語は、商品名やほかの指定と一緒でも読み取ること', () async {
      final proposal = await propose('アイスのカフェラテを一番大きいので2つ');

      expect(proposal.productQuery, 'カフェラテ');
      expect(proposal.temperature, TemperatureHint.ice);
      expect(proposal.sizeName, OrderDraftResolver.largestSize);
      expect(proposal.quantity, 2);
    });

    test('相対的なサイズの語は、否定・訂正の語があるときや両方出るときは読み取らないこと', () async {
      for (final text in ['一番小さいのじゃなくて', '小さい方か大きい方か', '最小と最大']) {
        expect((await propose(text)).sizeName, isNull, reason: text);
      }
    });

    test('何も読み取れない場合は、空の変更案の注文として返すこと', () async {
      final interpretation = await interpret('こんにちは');

      expect(interpretation.intent, OrderIntent.order);
      expect(interpretation.proposal.isEmpty, isTrue);
    });

    group('findStoreQuery', () {
      const storeNames = ['東京新宿店', '東京池袋店', '仙台駅前店'];

      String? find(String text, [List<String> names = storeNames]) =>
          StubOrderAssistantGateway.findStoreQuery(text, names);

      test('店舗名そのもの、または「店」を除いた名称を返すこと', () {
        expect(find('東京新宿店でお願い'), '東京新宿店');
        expect(find('仙台駅前でお願い'), '仙台駅前');
      });

      test('「〇〇店」の〇〇を返すこと', () {
        expect(find('渋谷店はある？'), '渋谷');
      });

      test('店舗名の一部に含まれる漢字語を返すこと', () {
        expect(find('池袋って店舗ある？'), '池袋');
        expect(find('駅前で'), '駅前');
      });

      test('該当する語が無ければ null を返すこと', () {
        expect(find('沖縄に店舗ある？'), isNull);
        expect(find('池袋って店舗ある？', const []), isNull);
      });
    });

    group('findExactStoreQuery（確度の高い段階だけ）', () {
      const storeNames = ['東京新宿店', '東京池袋店', '仙台駅前店'];

      String? find(String text, [List<String> names = storeNames]) =>
          StubOrderAssistantGateway.findExactStoreQuery(text, names);

      test('店舗名そのもの、または「店」を除いた名称を返すこと', () {
        expect(find('東京新宿店でお願い'), '東京新宿店');
        expect(find('仙台駅前でお願い'), '仙台駅前');
      });

      test('「〇〇店」の正規表現や漢字語の推測では一致させないこと', () {
        expect(find('渋谷店はある？'), isNull);
        expect(find('池袋って店舗ある？'), isNull);
        expect(find('駅前で'), isNull);
        expect(find('新宿ラテください'), isNull);
        expect(find('東京新宿店でお願い', const []), isNull);
      });

      test('最長一致を返すこと（店舗名そのものを、店を除いた名称より優先する）', () {
        expect(find('東京新宿店で', const ['新宿店', '東京新宿店']), '東京新宿店');
        expect(find('東京新宿で', const ['新宿店', '東京新宿店']), '東京新宿');
        expect(find('東京新宿店で', const ['東京新宿', '東京新宿店']), '東京新宿店');
      });

      test('英字は大文字小文字を区別せず照合すること', () {
        expect(find('abc店で', const ['ABC店']), 'ABC店');
      });

      test('findStoreQuery は、確度の高い一致があればそれを先に返すこと', () {
        expect(StubOrderAssistantGateway.findStoreQuery('東京新宿店でお願い', storeNames), '東京新宿店');
        expect(StubOrderAssistantGateway.findStoreQuery('渋谷店はある？', storeNames), '渋谷');
      });
    });

    group('findExactStoreName', () {
      const storeNames = ['東京新宿店', '東京池袋店', '仙台駅前店'];

      test('一致した店舗の完全な店舗名を返すこと', () {
        expect(StubOrderAssistantGateway.findExactStoreName('東京新宿店で', storeNames), '東京新宿店');
        expect(StubOrderAssistantGateway.findExactStoreName('仙台駅前でお願い', storeNames), '仙台駅前店');
      });

      test('一致しなければ null を返すこと', () {
        expect(StubOrderAssistantGateway.findExactStoreName('駅前で', storeNames), isNull);
        expect(StubOrderAssistantGateway.findExactStoreName('渋谷店で', storeNames), isNull);
        expect(StubOrderAssistantGateway.findExactStoreName('東京新宿店で', const []), isNull);
      });
    });

    test('ひらがな表記の温度・サイズを読み取ること', () async {
      final proposal = await propose('モカをあいすでとーるで');

      expect(proposal.temperature, TemperatureHint.ice);
      expect(proposal.sizeName, 'Tall');
      expect((await propose('ほっとでぐらんで')).temperature, TemperatureHint.hot);
      expect((await propose('ほっとでぐらんで')).sizeName, 'Grande');
      expect((await propose('しょーとで')).sizeName, 'Short');
      expect((await propose('べんてぃで')).sizeName, 'GG');
    });

    group('発話からの項目抽出（再利用できる静的関数）', () {
      test('normalizeText は英字を小文字に、全角数字を半角にそろえること', () {
        expect(StubOrderAssistantGateway.normalizeText('ICE ３つ'), 'ice 3つ');
      });

      test('findTemperature は語から温度を返し、無ければ null を返すこと', () {
        expect(StubOrderAssistantGateway.findTemperature('ホットで'), TemperatureHint.hot);
        expect(StubOrderAssistantGateway.findTemperature('ほっとで'), TemperatureHint.hot);
        expect(StubOrderAssistantGateway.findTemperature('冷たいの'), TemperatureHint.ice);
        expect(StubOrderAssistantGateway.findTemperature('あいすで'), TemperatureHint.ice);
        expect(StubOrderAssistantGateway.findTemperature('ホットとアイス'), TemperatureHint.hot);
        expect(StubOrderAssistantGateway.findTemperature('お願いします'), isNull);
      });

      test('findTemperatures はホット系・アイス系の両方を返すこと', () {
        expect(StubOrderAssistantGateway.findTemperatures('ホットかあいす'), {
          TemperatureHint.hot,
          TemperatureHint.ice,
        });
        expect(StubOrderAssistantGateway.findTemperatures('お願いします'), isEmpty);
      });

      test('findSizeName / findSizeNames は語からサイズ名を返すこと', () {
        expect(StubOrderAssistantGateway.findSizeName('トールで'), 'Tall');
        expect(StubOrderAssistantGateway.findSizeName('とーるで'), 'Tall');
        expect(StubOrderAssistantGateway.findSizeName('お願いします'), isNull);
        expect(StubOrderAssistantGateway.findSizeNames('グランデかとーる'), ['Tall', 'Grande']);
        // 同じサイズのカタカナとひらがなは1件にまとまる
        expect(StubOrderAssistantGateway.findSizeNames('トールとーる'), ['Tall']);
      });

      test('findQuantity は数字と数詞から数量を返すこと', () {
        expect(StubOrderAssistantGateway.findQuantity('3つ'), 3);
        expect(StubOrderAssistantGateway.findQuantity('ふたつ'), 2);
        expect(StubOrderAssistantGateway.findQuantity('お願いします'), isNull);
      });

      test('findUsage は語から利用方法を返すこと', () {
        expect(StubOrderAssistantGateway.findUsage('店内で'), OrderType.insideStore);
        expect(StubOrderAssistantGateway.findUsage('テイクアウトで'), OrderType.toGo);
        expect(StubOrderAssistantGateway.findUsage('お願いします'), isNull);
      });

      test('removeProductName は最長一致の商品名だけを取り除くこと', () {
        const names = ['抹茶', '抹茶ラテ', 'ロイヤルミルクティー'];

        expect(StubOrderAssistantGateway.removeProductName('抹茶ラテをアイスで', names), ' をアイスで');
        expect(StubOrderAssistantGateway.removeProductName('アイスで', names), 'アイスで');
      });

      test('ひらがなの語が他の一般的な語に含まれて誤検知しないこと', () {
        // 「あいす」「ほっと」「とーる」「ぐらんで」「しょーと」「べんてぃ」を含まない語
        for (final text in ['ありがとうございます', 'おすすめを教えて', 'ごはんにします', 'お願いします']) {
          expect(StubOrderAssistantGateway.findTemperature(text), isNull, reason: text);
          expect(StubOrderAssistantGateway.findSizeName(text), isNull, reason: text);
        }
      });
    });

    group('意図の判定', () {
      test('「間違えた」「取り消して」「戻して」は取り消しになること', () async {
        for (final text in ['あ、間違えた', '取り消して', '前の状態に戻して']) {
          expect((await interpret(text)).intent, OrderIntent.undo, reason: text);
        }
      });

      test('取り消しの語があっても、注文内容の指定があれば注文になること', () async {
        final interpretation = await interpret('間違えた、グランデで');

        expect(interpretation.intent, OrderIntent.order);
        expect(interpretation.proposal.sizeName, 'Grande');
      });

      test('値の無い「変えたい」は、項目の語から項目だけの変更になること', () async {
        final expected = {
          '店舗変えたい': EditTarget.store,
          'サイズを変更したい': EditTarget.size,
          '商品を変えたい': EditTarget.product,
        };

        for (final entry in expected.entries) {
          final interpretation = await interpret(entry.key);
          expect(interpretation.intent, OrderIntent.editField, reason: entry.key);
          expect(interpretation.targetField, entry.value, reason: entry.key);
        }
      });

      test('「変えたい」でも値があれば注文になること', () async {
        final interpretation = await interpret('サイズをトールに変えたい');

        expect(interpretation.intent, OrderIntent.order);
        expect(interpretation.proposal.sizeName, 'Tall');
      });

      test('項目が分からない「変えたい」は、注文（読み取れない）として扱うこと', () async {
        final interpretation = await interpret('変えたい');

        expect(interpretation.intent, OrderIntent.order);
        expect(interpretation.proposal.isEmpty, isTrue);
      });

      test('カテゴリ語を含む質問は、メニューの質問になること', () async {
        final expected = {
          'お茶って、どんな商品がある？': 'ティー',
          '紅茶はありますか': 'ティー',
          'コーヒーある？': 'コーヒー',
          'ラテってある？': 'ラテ',
        };

        for (final entry in expected.entries) {
          final interpretation = await interpret(entry.key);
          expect(interpretation.intent, OrderIntent.question, reason: entry.key);
          expect(interpretation.questionTopic, QuestionTopic.menu, reason: entry.key);
          expect(interpretation.categoryQuery, entry.value, reason: entry.key);
        }
      });

      test('店舗名や「店舗」を含む質問は、店舗の質問になること', () async {
        final byName = await interpret('新宿店ってある？');
        final byAsk = await interpret('池袋って店舗ある？');

        expect(byName.intent, OrderIntent.question);
        expect(byName.questionTopic, QuestionTopic.store);
        expect(byName.proposal.storeQuery, '新宿');
        expect(byAsk.intent, OrderIntent.question);
        expect(byAsk.questionTopic, QuestionTopic.store);
        expect(byAsk.proposal.storeQuery, '池袋');
      });

      test('値段を尋ねる質問は、価格の質問になること', () async {
        final interpretation = await interpret('カフェラテはいくら？');

        expect(interpretation.intent, OrderIntent.question);
        expect(interpretation.questionTopic, QuestionTopic.price);
      });

      test('質問の語があっても、温度やサイズなどの指定があれば注文になること', () async {
        final interpretation = await interpret('アイスのラテある？');

        expect(interpretation.intent, OrderIntent.order);
        expect(interpretation.proposal.temperature, TemperatureHint.ice);
      });

      test('別の商品を追加したい発話は、追加（addItem）になること', () async {
        for (final text in ['商品を追加したい', 'もう1品頼みたい', 'もう一品お願い', '別の商品もほしい', 'ほかの商品を追加で']) {
          final interpretation = await interpret(text);
          expect(interpretation.intent, OrderIntent.addItem, reason: text);
          expect(interpretation.proposal.isEmpty, isTrue, reason: text);
          expect(interpretation.reply, isNull, reason: text);
        }
      });

      test('追加の発話に商品名が含まれていれば、商品の候補も返すこと', () async {
        final byLead = await interpret('あとカフェラテも');
        final byWord = await interpret('抹茶ラテを追加で');
        // 商品名に含まれる「ミルク」はカスタマイズ語として数えない
        final withMilkInName = await interpret('ロイヤルミルクティーを追加したい');

        expect(byLead.intent, OrderIntent.addItem);
        expect(byLead.proposal.productQuery, 'カフェラテ');
        expect(byWord.intent, OrderIntent.addItem);
        expect(byWord.proposal.productQuery, '抹茶ラテ');
        expect(withMilkInName.intent, OrderIntent.addItem);
        expect(withMilkInName.proposal.productQuery, 'ロイヤルミルクティー');
      });

      test('商品のカスタマイズの追加は、追加（addItem）にせず注文（未対応の指定）のままであること', () async {
        for (final text in ['ホイップを追加して', 'ホイップを追加したい', 'シロップ追加で', 'ショットを追加で']) {
          final interpretation = await interpret(text);
          expect(interpretation.intent, OrderIntent.order, reason: text);
          expect(interpretation.proposal.unsupportedRequests, isNotEmpty, reason: text);
        }
      });

      test('「あと」で始まっても、商品名と末尾の「も」が無ければ追加にしないこと', () async {
        expect((await interpret('あとでお願いします')).intent, OrderIntent.order);
        expect((await interpret('あとカフェラテ')).intent, OrderIntent.order);
      });

      test('質問の語が無ければ、カテゴリ語だけでは注文のままであること', () async {
        final interpretation = await interpret('お茶');

        expect(interpretation.intent, OrderIntent.order);
      });
    });
  });
}
