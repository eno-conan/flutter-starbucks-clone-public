import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/user_ticket.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/e_ticket_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/e_ticket/e_ticket_use_in_store.dart';
import 'package:testingapp/screens/starbucks_user_side/e_ticket/main.dart';
import 'package:testingapp/screens/starbucks_user_side/gift/gift_starbucks_egift/egift_creation_screen.dart';
import 'package:testingapp/screens/starbucks_user_side/inbox/main.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

// eチケット・eGift 作成・Inbox のはみ出しを確かめる（#1400）。

const User _user = User(
  id: '123e4567-e89b-12d3-a456-426614174000',
  appMetadata: <String, dynamic>{},
  userMetadata: <String, dynamic>{},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
);

AvailableTicket _ticket() => AvailableTicket(
  userTicketId: 7,
  userId: _user.id,
  ticketType: 'STAR_REWARD',
  expiredAt: DateTime(2099, 12, 31),
  ticketName: 'ドリンク eTicket 300 ベンティサイズまでのお好きなドリンク',
);

void main() {
  testLayoutMatrix('eチケット画面（未ログイン）', (tester, size) async {
    await pumpScreen(
      tester,
      const ETicket(),
      size: size,
      overrides: <Override>[authStateProvider.overrideWith((ref) => Stream<User?>.value(null))],
    );
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('eチケット画面（ログイン済み・使えるチケットが 0 件）', (tester, size) async {
    await pumpScreen(
      tester,
      const ETicket(),
      size: size,
      overrides: <Override>[
        authStateProvider.overrideWith((ref) => Stream<User?>.value(_user)),
        // チケットのカードは、テストでは取得できないネットワーク画像を読むので、0 件で描画する
        availableTicketsProvider.overrideWith((ref) async => <AvailableTicket>[]),
        usedTicketsProvider.overrideWith((ref) async => <UsedTicket>[]),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('交換する'), findsOneWidget);
  });

  testLayoutMatrix('eチケットを店舗で使う画面（チケット名が長い）', (tester, size) async {
    await pumpScreen(
      tester,
      const ETicketUseInStore(ticketId: 7),
      size: size,
      overrides: <Override>[
        availableTicketsProvider.overrideWith((ref) async => <AvailableTicket>[_ticket()]),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('1 回限り'), findsOneWidget);
  });

  testLayoutMatrix('eGift 作成画面', (tester, size) async {
    await pumpScreen(tester, const GiftEgift(), size: size);
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('Inbox 画面', (tester, size) async {
    await pumpScreen(tester, const InboxTopPage(), size: size);
    await tester.pumpAndSettle();
  });
}
