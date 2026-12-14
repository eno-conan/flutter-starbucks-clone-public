import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:testingapp/constants/order_type.dart';
import 'package:testingapp/core/models/conversational_order.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/order_assistant_gateway.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/order_draft_resolver.dart';
import 'package:testingapp/services/mobile_order_pay/conversational_order/remote_order_assistant_gateway.dart';

// 常に決まった解釈結果を返す Gateway（代替系の確認用）
class _FixedGateway implements OrderAssistantGateway {
  const _FixedGateway(this.interpretation);
  final OrderInterpretation interpretation;

  @override
  Future<OrderInterpretation> interpret({
    required String text,
    required OrderAssistantContext context,
  }) async => interpretation;
}

// 常に失敗する Gateway
class _FailingGateway implements OrderAssistantGateway {
  const _FailingGateway();

  @override
  Future<OrderInterpretation> interpret({
    required String text,
    required OrderAssistantContext context,
  }) async => throw const OrderAssistantException('down', statusCode: 503);
}

void main() {
  const context = OrderAssistantContext(
    draft: OrderDraft(quantity: 2, usage: OrderType.toGo),
    productNames: ['カフェラテ'],
    storeNames: ['東京新宿店'],
  );

  RemoteOrderAssistantGateway gatewayWith(MockClientHandler handler, {String? token = 'token'}) {
    return RemoteOrderAssistantGateway(
      baseUrl: 'https://assistant.example.com',
      accessToken: () => token,
      client: MockClient(handler),
    );
  }

  http.Response resultResponse(Map<String, dynamic> result) {
    return http.Response.bytes(utf8.encode(jsonEncode({'result': result})), 200);
  }

  group('RemoteOrderAssistantGateway', () {
    test('Genkit のフロー形式で送信し、結果を変更案に変換すること', () async {
      late http.Request captured;
      final gateway = gatewayWith((request) async {
        captured = request;
        return resultResponse({
          'productQuery': 'カフェラテ',
          'temperature': 'ice',
          'sizeName': 'Tall',
          'quantity': 3,
          'storeQuery': '新宿',
          'usage': 'insideStore',
          'unsupportedRequests': ['ミルクの変更'],
        });
      });

      final interpretation = await gateway.interpret(text: 'アイスのカフェラテ', context: context);

      expect(captured.url.toString(), 'https://assistant.example.com/orderAssistant');
      expect(captured.headers['Authorization'], 'Bearer token');
      final sent = jsonDecode(captured.body) as Map<String, dynamic>;
      final data = sent['data'] as Map<String, dynamic>;
      expect(data['text'], 'アイスのカフェラテ');
      expect(data['draft'], {'quantity': '2', 'usage': 'TO GO(お持ち帰り)'});
      expect(data['productNames'], ['カフェラテ']);
      expect(data['history'], isEmpty);
      expect(data['categoryNames'], isEmpty);

      // intent が無い応答（旧形式）は、従来どおり注文の指定として扱う
      expect(interpretation.intent, OrderIntent.order);
      expect(interpretation.reply, isNull);
      final proposal = interpretation.proposal;
      expect(proposal.productQuery, 'カフェラテ');
      expect(proposal.temperature, TemperatureHint.ice);
      expect(proposal.sizeName, 'Tall');
      expect(proposal.quantity, 3);
      expect(proposal.storeQuery, '新宿');
      expect(proposal.usage, OrderType.insideStore);
      expect(proposal.unsupportedRequests, ['ミルクの変更']);
    });

    test('会話履歴とカテゴリ名を送信すること', () async {
      late http.Request captured;
      final gateway = gatewayWith((request) async {
        captured = request;
        return resultResponse({'intent': 'other'});
      });

      await gateway.interpret(
        text: 'それで',
        context: const OrderAssistantContext(
          draft: OrderDraft(),
          productNames: [],
          storeNames: [],
          history: [
            ConversationMessage(role: ConversationRole.user, text: 'ラテある？'),
            ConversationMessage(role: ConversationRole.assistant, text: 'ホットとアイスのどちらにしますか？'),
          ],
          categoryNames: ['コーヒー', 'ティー'],
        ),
      );

      final sent = jsonDecode(captured.body) as Map<String, dynamic>;
      final data = sent['data'] as Map<String, dynamic>;
      expect(data['history'], [
        {'role': 'user', 'text': 'ラテある？'},
        {'role': 'assistant', 'text': 'ホットとアイスのどちらにしますか？'},
      ]);
      expect(data['categoryNames'], ['コーヒー', 'ティー']);
    });

    test('intent と補助項目を解釈結果に変換すること', () async {
      final gateway = gatewayWith(
        (_) async => resultResponse({
          'intent': 'question',
          'questionTopic': 'menu',
          'categoryQuery': 'ティー',
          'targetField': 'store',
        }),
      );

      final interpretation = await gateway.interpret(text: 'お茶ある？', context: context);

      expect(interpretation.intent, OrderIntent.question);
      expect(interpretation.questionTopic, QuestionTopic.menu);
      expect(interpretation.categoryQuery, 'ティー');
      expect(interpretation.targetField, EditTarget.store);
      expect(interpretation.proposal.isEmpty, isTrue);
    });

    test('addItem を解釈結果に変換し、商品名が付いていれば productQuery に残すこと', () {
      final withoutProduct = RemoteOrderAssistantGateway.parseInterpretation({'intent': 'addItem'});
      final withProduct = RemoteOrderAssistantGateway.parseInterpretation({
        'intent': 'addItem',
        'productQuery': 'カフェラテ',
        'reply': 'こんにちは',
      });

      expect(withoutProduct.intent, OrderIntent.addItem);
      expect(withoutProduct.proposal.isEmpty, isTrue);
      expect(withProduct.intent, OrderIntent.addItem);
      expect(withProduct.proposal.productQuery, 'カフェラテ');
      // reply は intent が other のときだけ
      expect(withProduct.reply, isNull);
    });

    test('addItem では、発話に温度・数量などがあっても補完しないこと', () async {
      final gateway = gatewayWith(
        (_) async => resultResponse({'intent': 'addItem', 'productQuery': 'カフェラテ'}),
      );

      final interpretation = await gateway.interpret(
        text: 'あとカフェラテもホットのグランデで2つ、店内で',
        context: context,
      );

      expect(interpretation.intent, OrderIntent.addItem);
      expect(interpretation.proposal.productQuery, 'カフェラテ');
      expect(interpretation.proposal.temperature, isNull);
      expect(interpretation.proposal.sizeName, isNull);
      expect(interpretation.proposal.quantity, isNull);
      expect(interpretation.proposal.usage, isNull);
    });

    test('許可値以外の温度・利用方法・意図は捨てること', () {
      final interpretation = RemoteOrderAssistantGateway.parseInterpretation({
        'temperature': 'warm',
        'usage': 'driveThru',
        'intent': 'shout',
        'targetField': 'color',
        'questionTopic': 'weather',
      });

      expect(interpretation.proposal.temperature, isNull);
      expect(interpretation.proposal.usage, isNull);
      expect(interpretation.intent, OrderIntent.order);
      expect(interpretation.targetField, isNull);
      expect(interpretation.questionTopic, isNull);
    });

    test('reply は intent が other で、検証を通ったときだけ残すこと', () {
      OrderInterpretation parse(String intent, Object? reply) {
        return RemoteOrderAssistantGateway.parseInterpretation({'intent': intent, 'reply': reply});
      }

      expect(parse('other', 'こんにちは。ご注文はお決まりですか？').reply, 'こんにちは。ご注文はお決まりですか？');
      expect(parse('order', 'こんにちは').reply, isNull);
      expect(parse('question', 'こんにちは').reply, isNull);
      expect(parse('other', null).reply, isNull);
      expect(parse('other', 123).reply, isNull);
    });

    test('80字を超える・改行が2つ以上・価格や確定に触れる reply は捨てること', () {
      OrderInterpretation parse(String reply) {
        return RemoteOrderAssistantGateway.parseInterpretation({'intent': 'other', 'reply': reply});
      }

      expect(parse('あ' * 80).reply, isNotNull);
      expect(parse('あ' * 81).reply, isNull);
      expect(parse('一行目\n二行目').reply, isNotNull);
      expect(parse('一行目\n二行目\n三行目').reply, isNull);
      expect(parse('とてもお得で500円です').reply, isNull);
      expect(parse('税込みでご案内します').reply, isNull);
      expect(parse('注文を確定しました').reply, isNull);
      expect(parse('カートに入れました').reply, isNull);
      expect(parse('   ').reply, isNull);
    });

    group('店舗の質問での店舗候補の補完', () {
      const storeContext = OrderAssistantContext(
        draft: OrderDraft(),
        productNames: ['カフェラテ'],
        storeNames: ['東京新宿店', '東京池袋店', '仙台駅前店'],
      );

      Future<OrderInterpretation> interpretWith(String text, Map<String, dynamic> result) {
        final gateway = gatewayWith((_) async => resultResponse(result));
        return gateway.interpret(text: text, context: storeContext);
      }

      test('店舗の質問で店舗候補が無ければ、発話と店舗名から補うこと', () async {
        final interpretation = await interpretWith('池袋って店舗ある？', {
          'intent': 'question',
          'questionTopic': 'store',
        });

        expect(interpretation.intent, OrderIntent.question);
        expect(interpretation.questionTopic, QuestionTopic.store);
        expect(interpretation.proposal.storeQuery, '池袋');
      });

      test('モデルが店舗候補を返したときは上書きしないこと', () async {
        final interpretation = await interpretWith('池袋って店舗ある？', {
          'intent': 'question',
          'questionTopic': 'store',
          'storeQuery': '新宿',
        });

        expect(interpretation.proposal.storeQuery, '新宿');
      });

      test('該当する店舗名が無い発話では、店舗候補は null のままであること', () async {
        final interpretation = await interpretWith('沖縄に店舗ある？', {
          'intent': 'question',
          'questionTopic': 'store',
        });

        expect(interpretation.questionTopic, QuestionTopic.store);
        expect(interpretation.proposal.storeQuery, isNull);
      });

      test('質問でない、または店舗の質問でないときは補完しないこと', () async {
        final results = <Map<String, dynamic>>[
          {'intent': 'order'},
          {'intent': 'other'},
          {'intent': 'question', 'questionTopic': 'menu'},
          {'intent': 'question', 'questionTopic': 'price'},
          {'intent': 'question'},
        ];

        for (final result in results) {
          final interpretation = await interpretWith('池袋って店舗ある？', result);
          expect(interpretation.proposal.storeQuery, isNull, reason: '$result');
        }
      });

      test('補完しても、ほかの項目は変えないこと', () async {
        final interpretation = await interpretWith('池袋って店舗ある？', {
          'intent': 'question',
          'questionTopic': 'store',
          'categoryQuery': 'ティー',
        });

        expect(interpretation.proposal.storeQuery, '池袋');
        expect(interpretation.categoryQuery, 'ティー');
        expect(interpretation.proposal.unsupportedRequests, isEmpty);
      });
    });

    group('注文での店舗候補の補完（確度の高い一致だけ）', () {
      const orderContext = OrderAssistantContext(
        draft: OrderDraft(),
        productNames: ['メロンジュース', 'ロイヤルミルクティー', 'カフェラテ'],
        storeNames: ['東京新宿店', '東京池袋店', '仙台駅前店', '東京ミルク店'],
      );

      Future<OrderInterpretation> interpretWith(
        String text,
        Map<String, dynamic> result, {
        OrderAssistantContext assistantContext = orderContext,
      }) {
        final gateway = gatewayWith((_) async => resultResponse(result));
        return gateway.interpret(text: text, context: assistantContext);
      }

      test('末尾の店名をモデルが落としたとき、店舗名そのものを補い、ほかの項目は変えないこと', () async {
        final interpretation = await interpretWith('メロンジュースをベンティで、持ち帰りで、2つ、東京新宿店', {
          'intent': 'order',
          'productQuery': 'メロンジュース',
          'sizeName': 'GG',
          'quantity': 2,
          'usage': 'toGo',
          'unsupportedRequests': ['ミルクの変更'],
          'categoryQuery': 'ジュース',
        });

        expect(interpretation.intent, OrderIntent.order);
        expect(interpretation.proposal.storeQuery, '東京新宿店');
        expect(interpretation.proposal.productQuery, 'メロンジュース');
        expect(interpretation.proposal.sizeName, 'GG');
        expect(interpretation.proposal.quantity, 2);
        expect(interpretation.proposal.usage, OrderType.toGo);
        expect(interpretation.proposal.temperature, isNull);
        expect(interpretation.proposal.unsupportedRequests, ['ミルクの変更']);
        expect(interpretation.categoryQuery, 'ジュース');
      });

      test('末尾の「店」を除いた店名で言ったときも、完全な店舗名を補うこと', () async {
        final interpretation = await interpretWith('メロンジュースをベンティで、2つ、東京新宿で', {
          'intent': 'order',
          'productQuery': 'メロンジュース',
          'sizeName': 'GG',
          'quantity': 2,
        });

        expect(interpretation.proposal.storeQuery, '東京新宿店');
      });

      test('複数の店舗名に一致するときは、最長一致の店舗名を補うこと', () async {
        const longestContext = OrderAssistantContext(
          draft: OrderDraft(),
          productNames: [],
          storeNames: ['新宿店', '東京新宿店'],
        );

        final interpretation = await interpretWith('東京新宿でお願いします', {
          'intent': 'order',
        }, assistantContext: longestContext);

        expect(interpretation.proposal.storeQuery, '東京新宿店');
      });

      test('モデルが店舗候補を返したときは上書きしないこと', () async {
        final interpretation = await interpretWith('メロンジュースを2つ、東京新宿店', {
          'intent': 'order',
          'productQuery': 'メロンジュース',
          'storeQuery': '池袋',
        });

        expect(interpretation.proposal.storeQuery, '池袋');
      });

      test('「駅前で」のような曖昧な語・漢字語の推測、「〇〇店」の語では補完しないこと', () async {
        for (final text in ['駅前で、2つ', '渋谷店で2つ', '新宿ラテをください', '池袋で']) {
          final interpretation = await interpretWith(text, {'intent': 'order'});
          expect(interpretation.proposal.storeQuery, isNull, reason: text);
        }
      });

      test('2つ・駅前の発話では、数量は補っても店舗は補わないこと', () async {
        final interpretation = await interpretWith('駅前で、2つ', {'intent': 'order'});

        expect(interpretation.proposal.quantity, 2);
        expect(interpretation.proposal.storeQuery, isNull);
      });

      test('商品名と店名の語が重なっても誤補完しないこと', () async {
        // 店舗「東京ミルク店」と商品「ロイヤルミルクティー」
        final interpretation = await interpretWith('ロイヤルミルクティーをアイスで', {
          'intent': 'order',
          'productQuery': 'ロイヤルミルクティー',
          'temperature': 'ice',
        });
        expect(interpretation.proposal.storeQuery, isNull);

        // 店名の核「ミルク」が商品名に含まれる場合は、商品名を取り除いて照合するので補わない
        const overlapContext = OrderAssistantContext(
          draft: OrderDraft(),
          productNames: ['ロイヤルミルクティー'],
          storeNames: ['ミルク店'],
        );
        final overlapped = await interpretWith('ロイヤルミルクティーをアイスで', {
          'intent': 'order',
        }, assistantContext: overlapContext);
        expect(overlapped.proposal.storeQuery, isNull);
      });

      test('商品名を取り除いた残りに店名があれば補うこと', () async {
        const overlapContext = OrderAssistantContext(
          draft: OrderDraft(),
          productNames: ['ロイヤルミルクティー'],
          storeNames: ['ミルク店'],
        );

        final interpretation = await interpretWith('ロイヤルミルクティーをミルク店で', {
          'intent': 'order',
        }, assistantContext: overlapContext);

        expect(interpretation.proposal.storeQuery, 'ミルク店');
      });

      test('order・店舗の質問以外の意図では補完しないこと', () async {
        const intents = ['other', 'editField', 'undo', 'proceed', 'addItem'];

        for (final intent in intents) {
          final interpretation = await interpretWith('メロンジュースを2つ、東京新宿店', {'intent': intent});
          expect(interpretation.proposal.storeQuery, isNull, reason: intent);
        }
        for (final result in <Map<String, dynamic>>[
          {'intent': 'question', 'questionTopic': 'menu'},
          {'intent': 'question', 'questionTopic': 'price'},
        ]) {
          final interpretation = await interpretWith('東京新宿店', result);
          expect(interpretation.proposal.storeQuery, isNull, reason: '$result');
        }
      });

      test('店舗の質問での補完は従来どおり、漢字語の推測や「〇〇店」も使うこと', () async {
        final guessed = await interpretWith('駅前ってお店ある？', {
          'intent': 'question',
          'questionTopic': 'store',
        });
        final suffixed = await interpretWith('渋谷店ってある？', {
          'intent': 'question',
          'questionTopic': 'store',
        });
        final exact = await interpretWith('東京新宿店ってある？', {
          'intent': 'question',
          'questionTopic': 'store',
        });

        expect(guessed.proposal.storeQuery, '駅前');
        expect(suffixed.proposal.storeQuery, '渋谷');
        expect(exact.proposal.storeQuery, '東京新宿店');
      });
    });

    group('取りこぼした項目の補完', () {
      const complementContext = OrderAssistantContext(
        draft: OrderDraft(),
        productNames: ['カフェラテ', 'バニララテ', 'モカ', 'ロイヤルミルクティー', 'アイスコーヒー'],
        storeNames: ['東京新宿店', '仙台駅前店'],
      );

      // サーバー応答（result）を変換したうえで、補完を適用する
      OrderInterpretation complement(Map<String, dynamic> result, String text) {
        return RemoteOrderAssistantGateway.complementFields(
          RemoteOrderAssistantGateway.parseInterpretation(result),
          text: text,
          productNames: complementContext.productNames,
        );
      }

      test('店舗だけ返った注文で、温度と数量を発話から補い、店舗は残すこと', () async {
        final gateway = gatewayWith((_) async => resultResponse({'storeQuery': '駅前'}));

        final interpretation = await gateway.interpret(
          text: '駅前で、2つ。やっぱりホット',
          context: complementContext,
        );

        expect(interpretation.intent, OrderIntent.order);
        expect(interpretation.proposal.storeQuery, '駅前');
        expect(interpretation.proposal.temperature, TemperatureHint.hot);
        expect(interpretation.proposal.quantity, 2);
        expect(interpretation.proposal.sizeName, isNull);
        expect(interpretation.proposal.usage, isNull);
      });

      test('「二つ目」「1つ前」などの序数・参照や「もう一つ」は数量にしないこと', () {
        for (final text in ['二つ目で', '2つ目で', 'ひとつ目で', '1つ前のやつ', '３個目', 'もう一つ']) {
          final interpretation = complement({'intent': 'order'}, text);
          expect(interpretation.proposal.quantity, isNull, reason: text);
        }
      });

      test('序数のあとに別の数量があれば、その数量を補うこと', () {
        final interpretation = complement({'intent': 'order'}, 'ひとつ目を2つにして');

        expect(interpretation.proposal.quantity, 2);
      });

      test('数量が1〜10の範囲外なら補わないこと', () {
        expect(complement({'intent': 'order'}, '0個で').proposal.quantity, isNull);
        expect(complement({'intent': 'order'}, '11個で').proposal.quantity, isNull);
        expect(complement({'intent': 'order'}, '100杯').proposal.quantity, isNull);
        expect(complement({'intent': 'order'}, '1つで').proposal.quantity, 1);
        expect(complement({'intent': 'order'}, '10個で').proposal.quantity, 10);
      });

      test('否定・訂正の語があるときは、温度とサイズを補わないこと', () {
        for (final text in ['ホットじゃなくてアイスで', 'ホットではなくアイスで', 'トールでなくグランデで']) {
          final interpretation = complement({'intent': 'order'}, text);
          expect(interpretation.proposal.temperature, isNull, reason: text);
          expect(interpretation.proposal.sizeName, isNull, reason: text);
        }
      });

      group('相対的なサイズ（一番小さい・一番大きい）', () {
        const smallest = OrderDraftResolver.smallestSize;
        const largest = OrderDraftResolver.largestSize;

        test('最小を表す語は、モデルが別のサイズ名を返していても最小に上書きすること', () {
          for (final text in [
            '一番小さいで',
            'いちばん小さいのでお願いします',
            '最小サイズで',
            '最小で',
            '小さいのでお願い',
            '小さい方で',
            '小さいほうで',
            '一番小さいサイズで',
          ]) {
            final interpretation = complement({'intent': 'order', 'sizeName': 'Tall'}, text);
            expect(interpretation.proposal.sizeName, smallest, reason: text);
          }
        });

        test('最大を表す語は、モデルが別のサイズ名を返していても最大に上書きすること', () {
          for (final text in [
            '一番大きいの',
            'いちばん大きいで',
            '最大サイズで',
            '最大で',
            '大きいので',
            '大きい方で',
            '大きいほうで',
            '一番大きいサイズで',
          ]) {
            final interpretation = complement({'intent': 'order', 'sizeName': 'Tall'}, text);
            expect(interpretation.proposal.sizeName, largest, reason: text);
          }
        });

        test('モデルがサイズ名を返していなければ、相対的な指定で補うこと', () {
          expect(complement({'intent': 'order'}, '一番小さいで').proposal.sizeName, smallest);
          expect(complement({'intent': 'order'}, '一番大きいの').proposal.sizeName, largest);
        });

        test('サイズ以外の項目は変えないこと', () {
          final interpretation = complement({
            'intent': 'order',
            'productQuery': 'カフェラテ',
            'sizeName': 'Short',
            'temperature': 'ice',
            'quantity': 2,
          }, 'カフェラテの一番大きいの');

          expect(interpretation.proposal.sizeName, largest);
          expect(interpretation.proposal.productQuery, 'カフェラテ');
          expect(interpretation.proposal.temperature, TemperatureHint.ice);
          expect(interpretation.proposal.quantity, 2);
        });

        test('否定・訂正の語があるときは補完せず、モデルの値を残すこと', () {
          for (final text in ['一番小さいのじゃなくて', '一番大きいのではなく', '最小でなく', '大きいのじゃない']) {
            final withModelValue = complement({'intent': 'order', 'sizeName': 'Tall'}, text);
            expect(withModelValue.proposal.sizeName, 'Tall', reason: text);

            final withoutModelValue = complement({'intent': 'order'}, text);
            expect(withoutModelValue.proposal.sizeName, isNull, reason: text);
          }
        });

        test('小さいと大きいの両方が出る発話は補完せず、モデルの値を残すこと', () {
          for (final text in ['一番小さいのと一番大きいので迷う', '小さい方か大きい方か', '最小と最大の違いは']) {
            final withModelValue = complement({'intent': 'order', 'sizeName': 'Tall'}, text);
            expect(withModelValue.proposal.sizeName, 'Tall', reason: text);

            final withoutModelValue = complement({'intent': 'order'}, text);
            expect(withoutModelValue.proposal.sizeName, isNull, reason: text);
          }
        });

        test('order 以外の意図では補完しないこと', () {
          for (final intent in ['question', 'editField', 'undo', 'proceed', 'addItem', 'other']) {
            final interpretation = complement({'intent': intent}, '一番小さいで');
            expect(interpretation.intent.name, intent);
            expect(interpretation.proposal.isEmpty, isTrue, reason: intent);
          }
        });

        test('interpret の結果でも、モデルの sizeName を相対的な指定に置き換えること', () async {
          final gateway = gatewayWith(
            (_) async => resultResponse({'intent': 'order', 'sizeName': 'Tall'}),
          );

          final interpretation = await gateway.interpret(
            text: '一番小さいので',
            context: complementContext,
          );

          expect(interpretation.intent, OrderIntent.order);
          expect(interpretation.proposal.sizeName, smallest);
        });
      });

      test('否定・訂正の語があっても、モデルが返した温度は保持すること', () {
        final interpretation = complement({
          'intent': 'order',
          'temperature': 'ice',
        }, 'ホットじゃなくてアイスで');

        expect(interpretation.proposal.temperature, TemperatureHint.ice);
      });

      test('否定・訂正の語があっても、数量と利用方法は補うこと', () {
        final interpretation = complement({'intent': 'order'}, 'ホットじゃなくて、2つ店内で');

        expect(interpretation.proposal.temperature, isNull);
        expect(interpretation.proposal.quantity, 2);
        expect(interpretation.proposal.usage, OrderType.insideStore);
      });

      test('モデルが返した値は、発話の内容と違っても上書きしないこと', () {
        final interpretation = complement({
          'intent': 'order',
          'quantity': 3,
          'temperature': 'ice',
          'sizeName': 'Tall',
          'usage': 'toGo',
        }, 'ホットのグランデを2つ、店内で');

        expect(interpretation.proposal.quantity, 3);
        expect(interpretation.proposal.temperature, TemperatureHint.ice);
        expect(interpretation.proposal.sizeName, 'Tall');
        expect(interpretation.proposal.usage, OrderType.toGo);
      });

      test('数量・サイズ・利用方法の取りこぼしを補うこと（バニララテのグランデをテイクアウトで3つ）', () {
        final interpretation = complement({
          'intent': 'order',
          'productQuery': 'バニララテ',
          'sizeName': 'Grande',
          'usage': 'toGo',
        }, 'バニララテのグランデをテイクアウトで3つ');

        expect(interpretation.proposal.quantity, 3);
        expect(interpretation.proposal.productQuery, 'バニララテ');
        expect(interpretation.proposal.sizeName, 'Grande');
        expect(interpretation.proposal.usage, OrderType.toGo);
      });

      test('ひらがな表記のサイズと温度を補うこと（モカをあいすでとーるで）', () {
        final interpretation = complement({'intent': 'order', 'productQuery': 'モカ'}, 'モカをあいすでとーるで');

        expect(interpretation.proposal.productQuery, 'モカ');
        expect(interpretation.proposal.sizeName, 'Tall');
        expect(interpretation.proposal.temperature, TemperatureHint.ice);
      });

      test('order 以外の意図では補わないこと', () {
        const intents = ['question', 'editField', 'undo', 'proceed', 'addItem', 'other'];

        for (final intent in intents) {
          final interpretation = complement({'intent': intent}, 'ホットで2つ、グランデ、店内で');
          expect(interpretation.intent.name, intent);
          expect(interpretation.proposal.isEmpty, isTrue, reason: intent);
        }
      });

      test('商品名に含まれる語を、温度やサイズの指定と誤認しないこと', () {
        final milkTea = complement({'intent': 'order'}, 'ロイヤルミルクティーをアイスで');
        expect(milkTea.proposal.temperature, TemperatureHint.ice);
        expect(milkTea.proposal.sizeName, isNull);
        expect(milkTea.proposal.quantity, isNull);

        // 商品名「アイスコーヒー」の「アイス」は温度の指定として扱わない
        final icedCoffee = complement({'intent': 'order'}, 'アイスコーヒーをトールで');
        expect(icedCoffee.proposal.temperature, isNull);
        expect(icedCoffee.proposal.sizeName, 'Tall');
      });

      test('ホット系とアイス系の語が両方出る発話では、温度を補わないこと', () {
        for (final text in ['ホットかアイスで迷ってます', 'あいすとほっとの違いは？']) {
          expect(complement({'intent': 'order'}, text).proposal.temperature, isNull, reason: text);
        }
      });

      test('複数のサイズの語が出る発話では、サイズを補わないこと', () {
        final interpretation = complement({'intent': 'order'}, 'トールかグランデで迷う');

        expect(interpretation.proposal.sizeName, isNull);
      });

      test('補った項目以外は変えないこと', () {
        final interpretation = complement({
          'intent': 'order',
          'productQuery': 'カフェラテ',
          'storeQuery': '駅前',
          'unsupportedRequests': ['ミルクの変更'],
          'targetField': 'size',
          'categoryQuery': 'ティー',
        }, 'カフェラテをホットで');

        expect(interpretation.proposal.temperature, TemperatureHint.hot);
        expect(interpretation.proposal.productQuery, 'カフェラテ');
        expect(interpretation.proposal.storeQuery, '駅前');
        expect(interpretation.proposal.unsupportedRequests, ['ミルクの変更']);
        expect(interpretation.intent, OrderIntent.order);
        expect(interpretation.targetField, EditTarget.size);
        expect(interpretation.categoryQuery, 'ティー');
      });

      test('補うものが無いときは、同じ解釈結果をそのまま返すこと', () {
        final parsed = RemoteOrderAssistantGateway.parseInterpretation({'intent': 'order'});

        final result = RemoteOrderAssistantGateway.complementFields(
          parsed,
          text: 'こんにちは',
          productNames: complementContext.productNames,
        );

        expect(identical(result, parsed), isTrue);
      });
    });

    group('商品名だけの発話の補正', () {
      const bareContext = OrderAssistantContext(
        draft: OrderDraft(),
        productNames: ['カフェラテ', '抹茶ラテ', 'バニララテ', 'カフェモカ', 'ロイヤルミルクティー', 'アイスコーヒー'],
        storeNames: ['東京新宿店'],
        categoryNames: ['コーヒー', 'ティー', 'ジュース'],
      );

      // モデルの返信（雑談として扱った場合の定型文）
      const modelReply = 'ご注文の商品や温度、サイズなどをお知らせください。';

      Future<OrderInterpretation> interpretWith(String text, Map<String, dynamic> result) {
        final gateway = gatewayWith((_) async => resultResponse(result));
        return gateway.interpret(text: text, context: bareContext);
      }

      Future<OrderInterpretation> interpretAsOther(String text) {
        return interpretWith(text, {'intent': 'other', 'reply': modelReply});
      }

      test('「ラテ」でモデルが other を返したら、order・productQuery=ラテに補正し、reply は捨てること', () async {
        final interpretation = await interpretAsOther('ラテ');

        expect(interpretation.intent, OrderIntent.order);
        expect(interpretation.proposal.productQuery, 'ラテ');
        expect(interpretation.reply, isNull);
      });

      test('補正した結果の、ほかの項目は空であること', () async {
        final interpretation = await interpretAsOther('ラテ');

        expect(interpretation.proposal.temperature, isNull);
        expect(interpretation.proposal.sizeName, isNull);
        expect(interpretation.proposal.quantity, isNull);
        expect(interpretation.proposal.storeQuery, isNull);
        expect(interpretation.proposal.usage, isNull);
        expect(interpretation.proposal.unsupportedRequests, isEmpty);
        expect(interpretation.targetField, isNull);
        expect(interpretation.questionTopic, isNull);
        expect(interpretation.categoryQuery, isNull);
      });

      test('「モカ」「ティー」「抹茶」など商品名の一部になる語も order に補正すること', () async {
        for (final text in ['モカ', 'ティー', '抹茶']) {
          final interpretation = await interpretAsOther(text);

          expect(interpretation.intent, OrderIntent.order, reason: text);
          expect(interpretation.proposal.productQuery, text, reason: text);
          expect(interpretation.reply, isNull, reason: text);
        }
      });

      test('商品名に完全一致する発話も order に補正すること', () async {
        final interpretation = await interpretAsOther('カフェラテ');

        expect(interpretation.intent, OrderIntent.order);
        expect(interpretation.proposal.productQuery, 'カフェラテ');
      });

      test('末尾の丁寧語・助詞・句読点を除いた核で補正すること', () async {
        for (final text in [
          'ラテください',
          'ラテをお願いします',
          'ラテをください',
          'ラテお願いします',
          'ラテお願い',
          'ラテちょうだい',
          'ラテを',
          'ラテで',
          'ラテ。',
          'ラテ！',
          'ラテ?',
          '  ラテ  ',
          'ラテ、お願いします',
          'ラテください。',
        ]) {
          final interpretation = await interpretAsOther(text);

          expect(interpretation.intent, OrderIntent.order, reason: text);
          expect(interpretation.proposal.productQuery, 'ラテ', reason: text);
        }
      });

      test('カテゴリ名だけに一致する「コーヒー」は、question・menu・categoryQuery に補正すること', () async {
        // 商品名に「コーヒー」を含まない文脈で確認する（含む文脈では order を優先する）
        const categoryOnlyContext = OrderAssistantContext(
          draft: OrderDraft(),
          productNames: ['カフェラテ', 'ロイヤルミルクティー'],
          storeNames: ['東京新宿店'],
          categoryNames: ['コーヒー', 'ティー'],
        );
        final gateway = gatewayWith(
          (_) async => resultResponse({'intent': 'other', 'reply': modelReply}),
        );

        for (final text in ['コーヒー', 'コーヒーください', 'コーヒーを']) {
          final interpretation = await gateway.interpret(text: text, context: categoryOnlyContext);

          expect(interpretation.intent, OrderIntent.question, reason: text);
          expect(interpretation.questionTopic, QuestionTopic.menu, reason: text);
          expect(interpretation.categoryQuery, 'コーヒー', reason: text);
          expect(interpretation.proposal.isEmpty, isTrue, reason: text);
          expect(interpretation.reply, isNull, reason: text);
        }
      });

      test('カテゴリ名でも商品名の一部に含まれる語は、order を優先すること', () async {
        final interpretation = await interpretAsOther('コーヒー');

        // bareContext には「アイスコーヒー」がある
        expect(interpretation.intent, OrderIntent.order);
        expect(interpretation.proposal.productQuery, 'コーヒー');
        expect(interpretation.categoryQuery, isNull);
      });

      test('挨拶・雑談は other のまま、モデルの reply も保持すること', () async {
        for (final text in ['ありがとう', 'こんにちは', 'おはようございます']) {
          final interpretation = await interpretAsOther(text);

          expect(interpretation.intent, OrderIntent.other, reason: text);
          expect(interpretation.reply, modelReply, reason: text);
          expect(interpretation.proposal.isEmpty, isTrue, reason: text);
        }
      });

      test('核以外の内容を含む発話は補正しないこと', () async {
        for (final text in ['ラテって何', 'ありがとうラテ', 'ラテはある？', 'ラテが好き', 'ラテとモカ']) {
          final interpretation = await interpretAsOther(text);

          expect(interpretation.intent, OrderIntent.other, reason: text);
          expect(interpretation.reply, modelReply, reason: text);
          expect(interpretation.proposal.isEmpty, isTrue, reason: text);
        }
      });

      test('核が1文字なら補正しないこと', () async {
        for (final text in ['ラ', 'ラを', '茶', 'ラください']) {
          final interpretation = await interpretAsOther(text);

          expect(interpretation.intent, OrderIntent.other, reason: text);
          expect(interpretation.reply, modelReply, reason: text);
        }
      });

      test('空や記号だけの発話は補正しないこと', () async {
        for (final text in ['', '   ', '。', 'を', 'ください']) {
          final interpretation = await interpretAsOther(text);

          expect(interpretation.intent, OrderIntent.other, reason: text);
        }
      });

      test('モデルが other 以外を返したときは何もしないこと', () async {
        final results = <Map<String, dynamic>>[
          {'intent': 'order'},
          {'intent': 'order', 'productQuery': 'カフェラテ'},
          {'intent': 'question', 'questionTopic': 'menu'},
          {'intent': 'question', 'questionTopic': 'price'},
          {'intent': 'addItem', 'productQuery': 'カフェモカ'},
          {'intent': 'editField', 'targetField': 'size'},
          {'intent': 'undo'},
          {'intent': 'proceed'},
        ];

        for (final result in results) {
          final interpretation = await interpretWith('ラテ', result);

          expect(interpretation.intent.name, result['intent'], reason: '$result');
          expect(interpretation.proposal.productQuery, result['productQuery'], reason: '$result');
          expect(interpretation.categoryQuery, result['categoryQuery'], reason: '$result');
          expect(interpretation.questionTopic?.name, result['questionTopic'], reason: '$result');
        }
      });

      test('変更案が空でない other は補正しないこと', () {
        final parsed = RemoteOrderAssistantGateway.parseInterpretation({
          'intent': 'other',
          'temperature': 'ice',
        });

        final result = RemoteOrderAssistantGateway.complementBareProductName(
          parsed,
          text: 'ラテ',
          productNames: bareContext.productNames,
          categoryNames: bareContext.categoryNames,
        );

        expect(identical(result, parsed), isTrue);
      });

      test('補正しないときは、同じ解釈結果をそのまま返すこと', () {
        final parsed = RemoteOrderAssistantGateway.parseInterpretation({
          'intent': 'other',
          'reply': modelReply,
        });

        final result = RemoteOrderAssistantGateway.complementBareProductName(
          parsed,
          text: 'こんにちは',
          productNames: bareContext.productNames,
          categoryNames: bareContext.categoryNames,
        );

        expect(identical(result, parsed), isTrue);
      });

      test('英字は大文字小文字をそろえて照合し、productQuery は発話のままにすること', () {
        final parsed = RemoteOrderAssistantGateway.parseInterpretation({'intent': 'other'});

        final result = RemoteOrderAssistantGateway.complementBareProductName(
          parsed,
          text: 'Latte',
          productNames: const ['Cafe Latte'],
        );

        expect(result.intent, OrderIntent.order);
        expect(result.proposal.productQuery, 'Latte');
      });
    });

    group('メニューの質問のカテゴリの検証', () {
      const menuContext = OrderAssistantContext(
        draft: OrderDraft(),
        productNames: ['メロンジュース', 'カフェラテ', 'ロイヤルミルクティー', 'アイスコーヒー'],
        storeNames: ['東京新宿店'],
        categoryNames: ['コーヒー', 'ティー', 'ラテ'],
      );

      Future<OrderInterpretation> interpretWith(String text, Map<String, dynamic> result) {
        final gateway = gatewayWith((_) async => resultResponse(result));
        return gateway.interpret(text: text, context: menuContext);
      }

      Map<String, dynamic> menuQuestion({String? categoryQuery, String? productQuery}) {
        return {
          'intent': 'question',
          'questionTopic': 'menu',
          'categoryQuery': ?categoryQuery,
          'productQuery': ?productQuery,
        };
      }

      test('発話に無いカテゴリは捨て、発話中の語で商品名を検索すること', () async {
        final interpretation = await interpretWith('メロン系統ある？', menuQuestion(categoryQuery: 'ティー'));

        expect(interpretation.intent, OrderIntent.question);
        expect(interpretation.questionTopic, QuestionTopic.menu);
        expect(interpretation.categoryQuery, isNull);
        expect(interpretation.proposal.productQuery, 'メロン');
      });

      test('カテゴリの言い換え（お茶・紅茶）が発話にあれば、カテゴリを保つこと', () async {
        for (final text in ['お茶系ある？', '紅茶ってある？', 'ティーある？']) {
          final interpretation = await interpretWith(text, menuQuestion(categoryQuery: 'ティー'));

          expect(interpretation.categoryQuery, 'ティー', reason: text);
          expect(interpretation.proposal.productQuery, isNull, reason: text);
        }
      });

      test('カテゴリが発話に含まれていれば保つこと', () async {
        final coffee = await interpretWith('コーヒーある？', menuQuestion(categoryQuery: 'コーヒー'));
        final latte = await interpretWith('ラテ系ある？', menuQuestion(categoryQuery: 'ラテ'));
        final spaced = await interpretWith('コー ヒー、ある？', menuQuestion(categoryQuery: 'コーヒー'));

        expect(coffee.categoryQuery, 'コーヒー');
        expect(coffee.proposal.productQuery, isNull);
        expect(latte.categoryQuery, 'ラテ');
        expect(latte.proposal.productQuery, isNull);
        expect(spaced.categoryQuery, 'コーヒー');
      });

      test('言い換えの対応が無く、発話にも無いカテゴリは捨てること', () async {
        // 「お茶」は「コーヒー」の言い換えではない
        final interpretation = await interpretWith('お茶系ある？', menuQuestion(categoryQuery: 'コーヒー'));

        expect(interpretation.categoryQuery, isNull);
        expect(interpretation.proposal.productQuery, isNull);
      });

      test('モデルが productQuery を返したときは保ち、カテゴリだけ捨てること', () async {
        final interpretation = await interpretWith(
          'メロン系統ある？',
          menuQuestion(categoryQuery: 'ティー', productQuery: 'メロン'),
        );

        expect(interpretation.categoryQuery, isNull);
        expect(interpretation.proposal.productQuery, 'メロン');

        // 発話から取り出せる語とは別の値でも、モデルの値を上書きしない
        final other = await interpretWith(
          'メロン系統ある？',
          menuQuestion(categoryQuery: 'ティー', productQuery: 'メロンジュース'),
        );

        expect(other.categoryQuery, isNull);
        expect(other.proposal.productQuery, 'メロンジュース');
      });

      test('検索語が見つからなければ、productQuery は null のままカテゴリを捨てること', () async {
        // 「系統」「ある」は商品名に含まれない
        final interpretation = await interpretWith('系統ある？', menuQuestion(categoryQuery: 'ティー'));

        expect(interpretation.intent, OrderIntent.question);
        expect(interpretation.questionTopic, QuestionTopic.menu);
        expect(interpretation.categoryQuery, isNull);
        expect(interpretation.proposal.productQuery, isNull);
      });

      test('商品名に部分一致する語のうち、最長のものを検索語にすること', () async {
        final interpretation = await interpretWith(
          'ラテとミルクティー系ある？',
          menuQuestion(categoryQuery: 'コーヒー'),
        );

        expect(interpretation.categoryQuery, isNull);
        expect(interpretation.proposal.productQuery, 'ミルクティー');
      });

      test('ほかのフィールドは変えないこと', () async {
        final interpretation = await interpretWith('メロン系統ある？', {
          ...menuQuestion(categoryQuery: 'ティー'),
          'storeQuery': '新宿',
          'unsupportedRequests': ['ミルクの変更'],
          'targetField': 'size',
        });

        expect(interpretation.proposal.productQuery, 'メロン');
        expect(interpretation.proposal.storeQuery, '新宿');
        expect(interpretation.proposal.unsupportedRequests, ['ミルクの変更']);
        expect(interpretation.targetField, EditTarget.size);
        expect(interpretation.reply, isNull);
      });

      test('メニューの質問以外、またはカテゴリが無いときは何もしないこと', () {
        final results = <Map<String, dynamic>>[
          {'intent': 'order', 'categoryQuery': 'ティー'},
          {'intent': 'other', 'categoryQuery': 'ティー'},
          {'intent': 'question', 'questionTopic': 'store', 'categoryQuery': 'ティー'},
          {'intent': 'question', 'questionTopic': 'price', 'categoryQuery': 'ティー'},
          {'intent': 'question', 'questionTopic': 'menu'},
        ];

        for (final result in results) {
          final parsed = RemoteOrderAssistantGateway.parseInterpretation(result);

          final corrected = RemoteOrderAssistantGateway.correctMenuQuestion(
            parsed,
            text: 'メロン系統ある？',
            productNames: menuContext.productNames,
          );

          expect(identical(corrected, parsed), isTrue, reason: '$result');
        }
      });

      test('カテゴリが妥当なときは、同じ解釈結果をそのまま返すこと', () {
        final parsed = RemoteOrderAssistantGateway.parseInterpretation(
          menuQuestion(categoryQuery: 'ティー'),
        );

        final corrected = RemoteOrderAssistantGateway.correctMenuQuestion(
          parsed,
          text: 'お茶ある？',
          productNames: menuContext.productNames,
        );

        expect(identical(corrected, parsed), isTrue);
      });
    });

    test('未ログインなら送信せずに失敗すること', () async {
      final gateway = gatewayWith((_) async => fail('送信しないこと'), token: null);

      await expectLater(
        gateway.interpret(text: 'カフェラテ', context: context),
        throwsA(isA<OrderAssistantException>()),
      );
    });

    test('サーバーがエラーを返したら失敗すること', () async {
      final gateway = gatewayWith((_) async => http.Response('{"error":{}}', 401));

      await expectLater(
        gateway.interpret(text: 'カフェラテ', context: context),
        throwsA(isA<OrderAssistantException>().having((e) => e.statusCode, 'statusCode', 401)),
      );
    });
  });

  group('FallbackOrderAssistantGateway', () {
    test('主系が成功したら主系の結果を返すこと', () async {
      const gateway = FallbackOrderAssistantGateway(
        primary: _FixedGateway(
          OrderInterpretation(proposal: OrderPatchProposal(productQuery: '主系')),
        ),
        fallback: _FixedGateway(
          OrderInterpretation(proposal: OrderPatchProposal(productQuery: '代替')),
        ),
      );

      final interpretation = await gateway.interpret(text: 'x', context: context);

      expect(interpretation.proposal.productQuery, '主系');
    });

    test('主系が失敗したら代替系で解釈すること', () async {
      const gateway = FallbackOrderAssistantGateway(
        primary: _FailingGateway(),
        fallback: _FixedGateway(
          OrderInterpretation(proposal: OrderPatchProposal(productQuery: '代替')),
        ),
      );

      final interpretation = await gateway.interpret(text: 'x', context: context);

      expect(interpretation.proposal.productQuery, '代替');
    });
  });

  group('OrderAssistantContext.buildHistory', () {
    ConversationMessage user(String text) =>
        ConversationMessage(role: ConversationRole.user, text: text);
    ConversationMessage assistant(String text) =>
        ConversationMessage(role: ConversationRole.assistant, text: text);

    test('最初の挨拶を除き、直近6発言を古い順に返すこと', () {
      final messages = [
        assistant('挨拶'),
        for (var i = 1; i <= 5; i++) ...[user('u$i'), assistant('a$i')],
      ];

      final history = OrderAssistantContext.buildHistory(messages);

      expect(history.map((m) => m.text), ['u3', 'a3', 'u4', 'a4', 'u5', 'a5']);
    });

    test('発言が少なければ、挨拶だけを除いてすべて返すこと', () {
      final history = OrderAssistantContext.buildHistory([assistant('挨拶'), user('ラテ')]);

      expect(history.map((m) => m.text), ['ラテ']);
      expect(OrderAssistantContext.buildHistory([assistant('挨拶')]), isEmpty);
    });

    test('直前のアシスタント発言にだけ、選択肢のラベルを添えること', () {
      final history = OrderAssistantContext.buildHistory(
        [assistant('挨拶'), assistant('どちらにしますか？'), user('ホット'), assistant('サイズは？')],
        lastChoiceLabels: ['Short', 'Tall'],
      );

      expect(history.map((m) => m.text), ['どちらにしますか？', 'ホット', 'サイズは？（選択肢：Short／Tall）']);
    });

    test('直前の発言が利用者のものなら、選択肢は添えないこと', () {
      final history = OrderAssistantContext.buildHistory(
        [assistant('挨拶'), user('ラテ')],
        lastChoiceLabels: ['ホット'],
      );

      expect(history.single.text, 'ラテ');
    });

    test('各発言を300字で切ること', () {
      final history = OrderAssistantContext.buildHistory([assistant('挨拶'), user('あ' * 400)]);

      expect(history.single.text.length, 300);
    });
  });
}
