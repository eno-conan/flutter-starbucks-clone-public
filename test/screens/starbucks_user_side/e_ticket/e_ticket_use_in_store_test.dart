import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:testingapp/constants/e_ticket_qr.dart';
import 'package:testingapp/core/models/user_ticket.dart';
import 'package:testingapp/provider/e_ticket_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/e_ticket/e_ticket_use_in_store.dart';
import 'package:testingapp/screens/starbucks_user_side/e_ticket/widgets/tab_available_tickets.dart';

import '../../../helpers/tier1_screen.dart';

/// 期待する挙動（設計書 0015 / Issue #1354）:
/// - 「店舗で使う」から、そのチケットの QR 画面へ遷移する（チケット ID はクエリで渡す）
/// - 画面は、チケット名・QR（誰のどのチケットかの値）・注意事項（利用期限・1 回のみ・共有しない）を出す
/// - 使用済み・期限切れ・見つからない・読み込み失敗のときは、QR を出さずに理由を出す
const String _userId = '123e4567-e89b-12d3-a456-426614174000';

AvailableTicket _ticket({int id = 7, String name = 'ドリンク eTicket 300', DateTime? expiredAt}) =>
    AvailableTicket(
      userTicketId: id,
      userId: _userId,
      ticketType: 'STAR_REWARD',
      expiredAt: expiredAt ?? DateTime(2099, 12, 31),
      ticketName: name,
    );

Override _tickets(List<AvailableTicket> tickets) =>
    availableTicketsProvider.overrideWith((ref) async => tickets);

void main() {
  group('ETicketUseInStore', () {
    Future<void> pumpScreen_(
      WidgetTester tester, {
      required int? ticketId,
      required Override tickets,
      Size size = defaultPhoneSize,
    }) async {
      await pumpScreen(
        tester,
        ETicketUseInStore(ticketId: ticketId),
        overrides: [tickets],
        size: size,
      );
      await tester.pumpAndSettle();
    }

    testWidgets('有効なチケットでは、チケット名・QR・注意事項 3 点を表示すること', (tester) async {
      await pumpScreen_(tester, ticketId: 7, tickets: _tickets([_ticket()]));

      expect(find.text('ドリンク eTicket 300'), findsOneWidget, reason: 'ヘッダーのチケット名');
      expect(find.text('・利用期限: 2099年12月31日 まで'), findsOneWidget);
      expect(find.textContaining('1 回限り'), findsOneWidget);
      expect(find.textContaining('他の人に見せたり'), findsOneWidget);
    });

    testWidgets('QR の値は誰のどのチケットかを表し、大きさは 7 割であること', (tester) async {
      await pumpScreen_(tester, ticketId: 7, tickets: _tickets([_ticket()]));

      final code = tester.widget<ETicketQrCode>(find.byType(ETicketQrCode));
      expect(code.data, 'eticket:v1:$_userId:7');
      final qr = tester.widget<QrImageView>(find.byType(QrImageView));
      expect(qr.size, eTicketQrSize);
      expect(qr.padding, eTicketQrPadding);
    });

    testWidgets('複数のチケットがあっても、指定した ID のチケットだけを表示すること', (tester) async {
      await pumpScreen_(
        tester,
        ticketId: 8,
        tickets: _tickets([_ticket(), _ticket(id: 8, name: '別のチケット')]),
      );

      expect(find.text('別のチケット'), findsOneWidget);
      expect(find.text('ドリンク eTicket 300'), findsNothing);
      final code = tester.widget<ETicketQrCode>(find.byType(ETicketQrCode));
      expect(code.data, endsWith(':8'));
    });

    testWidgets('一覧に無い ID（使用済み・他人のチケットなど）では、QR を出さずに理由を表示すること', (tester) async {
      await pumpScreen_(tester, ticketId: 999, tickets: _tickets([_ticket()]));

      expect(find.textContaining('利用できません'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
    });

    testWidgets('ID が数字でないとき（null）も、QR を出さずに理由を表示すること', (tester) async {
      await pumpScreen_(tester, ticketId: null, tickets: _tickets([_ticket()]));

      expect(find.textContaining('利用できません'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
    });

    testWidgets('利用期限が切れているときは、QR を出さずに理由を表示すること', (tester) async {
      await pumpScreen_(
        tester,
        ticketId: 7,
        tickets: _tickets([_ticket(expiredAt: DateTime(2000))]),
      );

      expect(find.textContaining('利用期限が切れています'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
    });

    testWidgets('読み込み中は、QR を出さずに読み込み表示にすること', (tester) async {
      await pumpScreen(
        tester,
        const ETicketUseInStore(ticketId: 7),
        overrides: [
          availableTicketsProvider.overrideWith((ref) => Completer<List<AvailableTicket>>().future),
        ],
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
    });

    testWidgets('読み込みに失敗したときは、QR を出さずに理由を表示すること', (tester) async {
      await pumpScreen_(
        tester,
        ticketId: 7,
        tickets: availableTicketsProvider.overrideWith((ref) async => throw Exception('失敗')),
      );

      expect(find.textContaining('読み込みに失敗しました'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
    });

    testWidgets('幅 360px で、長いチケット名でも溢れないこと', (tester) async {
      await pumpScreen_(
        tester,
        ticketId: 7,
        tickets: _tickets([_ticket(name: 'ドリンク・フード・コーヒー豆/ティー eTicket 800（とても長いチケット名のテスト）')]),
        size: const Size(360, 640),
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(QrImageView), findsOneWidget);
    });
  });

  group('ETicketUseInStore のクエリ', () {
    test('チケット ID を、遷移先のクエリにして渡すこと', () {
      expect(
        ETicketUseInStore.locationFor(7),
        '/starbucks_eticket_available_use_in_store?ticketId=7',
      );
    });

    test('クエリの文字列から、数字だけをチケット ID として取り出すこと', () {
      expect(ETicketUseInStore.parseTicketId('7'), 7);
      expect(ETicketUseInStore.parseTicketId(''), isNull);
      expect(ETicketUseInStore.parseTicketId(null), isNull);
      expect(ETicketUseInStore.parseTicketId('abc'), isNull);
      expect(ETicketUseInStore.parseTicketId('7; DROP'), isNull);
    });

    test('パスは / から始まること', () {
      expect(ETicketUseInStore.routeName, startsWith('/'));
    });
  });

  group('「店舗で使う」ボタン', () {
    testWidgets('押すと、そのチケットの QR 画面へ、チケット ID をクエリにして遷移すること', (tester) async {
      String? pushedLocation;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (context, state) => Scaffold(
              body: SingleChildScrollView(child: AvailableTicketCard(ticket: _ticket())),
            ),
          ),
          GoRoute(
            path: ETicketUseInStore.routeName,
            builder: (context, state) {
              pushedLocation = state.uri.toString();
              return const Scaffold(body: Text('QR 画面'));
            },
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      // 画像の読み込み失敗（テストではネットワークに出られない）は、この検証の対象外
      tester.takeException();

      await tester.tap(find.text('店舗で使う'));
      await tester.pumpAndSettle();

      expect(find.text('QR 画面'), findsOneWidget);
      expect(pushedLocation, '/starbucks_eticket_available_use_in_store?ticketId=7');
    });
  });
}
