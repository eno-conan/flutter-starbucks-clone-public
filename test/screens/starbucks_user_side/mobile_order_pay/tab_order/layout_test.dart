import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/constants/order_type.dart';
import 'package:testingapp/core/models/conversational_order.dart';
import 'package:testingapp/core/models/product_detail.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/connectivity_check_provider.dart';
import 'package:testingapp/provider/conversational_order_provider.dart';
import 'package:testingapp/provider/store_wait_time_provider.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/mobileorder_tab_container.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/conversational_order.dart';

import '../../../../helpers/layout_matrix.dart';
import '../../../../helpers/tier1_screen.dart';

// モバイルオーダーのタブ・チャット注文のはみ出しを確かめる（#1400）。

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

class _FakeStoreWaitTimeNotifier extends StoreWaitTimeNotifier {
  @override
  Future<void> fetchStoreWaitTimes() async {}
}

// 用意した状態をそのまま返す（発話解釈・店舗やカタログの取得は行わない）
class _FixedStateNotifier extends ConversationalOrderNotifier {
  _FixedStateNotifier(this._state);

  final ConversationalOrderState _state;

  @override
  ConversationalOrderState build() => _state;
}

ConversationalOrderState _richState() {
  final cafeLatte = ProductDetail(
    id: 12,
    name: 'ダーク モカ チップ クリーム フラペチーノ',
    description: '',
    temperatureTypeList: const ['HOT', 'ICE'],
    temperatureTypeIds: const [1, 2],
    sizeList: const ['Short', 'Tall', 'Grande', 'GG'],
    sizeIds: const [1, 2, 3, 4],
    price: const [400, 450, 500, 550],
  );
  return ConversationalOrderState(
    messages: const [
      ConversationMessage(role: ConversationRole.assistant, text: 'ご注文を伺います。'),
      ConversationMessage(role: ConversationRole.user, text: '新宿店でアイスのカフェラテをグランデで2つ、持ち帰りで'),
      ConversationMessage(role: ConversationRole.assistant, text: '次の内容で承りました。修正があれば続けて入力してください。'),
    ],
    draft: OrderDraft(
      product: cafeLatte,
      temperatureTypeId: 2,
      temperatureName: 'アイス',
      sizeId: 3,
      sizeName: 'Grande',
      unitPrice: 500,
      quantity: 2,
      storeNumber: '0003',
      storeName: 'スターバックス コーヒー 東京ミッドタウン日比谷店',
      usage: OrderType.toGo,
    ),
    choices: const ['アイス', 'ホット'],
    quickReplies: const [
      QuickReply(
        label: '前回と同じ：ダーク モカ チップ クリーム フラペチーノ ICE Grande',
        message: '前回と同じ',
        proposal: OrderPatchProposal(productQuery: 'カフェラテ'),
      ),
      QuickReply.pickProduct(),
      QuickReply.pickStore(label: '店舗から選ぶ'),
    ],
  );
}

void main() {
  List<Override> tabOverrides(ConnectivityResult connectivity) {
    final supabase = _MockSupabaseClient();
    final goTrue = _MockGoTrueClient();
    when(() => supabase.auth).thenReturn(goTrue);
    when(() => goTrue.currentUser).thenReturn(null);
    return <Override>[
      connectivityCheckProvider.overrideWith(
        (ref) => Stream<List<ConnectivityResult>>.value(<ConnectivityResult>[connectivity]),
      ),
      authStateProvider.overrideWith((ref) => Stream<User?>.value(null)),
      supabaseClientProvider.overrideWithValue(supabase),
      storeWaitTimeProvider.overrideWith(_FakeStoreWaitTimeNotifier.new),
    ];
  }

  testLayoutMatrix('Mobile Order & Pay タブ（未ログイン）', (tester, size) async {
    await pumpScreen(
      tester,
      const MobileOrderTabContainer(),
      size: size,
      overrides: tabOverrides(ConnectivityResult.wifi),
    );
    await tester.pumpAndSettle();
    expect(find.text('ご利用にはログインが必要です'), findsOneWidget);
  });

  testLayoutMatrix('Mobile Order & Pay タブ（オフライン）', (tester, size) async {
    await pumpScreen(
      tester,
      const MobileOrderTabContainer(),
      size: size,
      overrides: tabOverrides(ConnectivityResult.none),
    );
    await tester.pumpAndSettle();
    expect(find.text('通信エラーが発生しました。'), findsOneWidget);
  });

  testLayoutMatrix('チャット注文（返信・選択肢・注文内容が全部出ている）', (tester, size) async {
    await pumpScreen(
      tester,
      const MobileOrderConversationalOrder(),
      size: size,
      overrides: <Override>[
        conversationalOrderProvider.overrideWith(() => _FixedStateNotifier(_richState())),
      ],
    );
    await tester.pump();
    expect(find.text('ご注文を伺います。'), findsOneWidget);
  });
}
