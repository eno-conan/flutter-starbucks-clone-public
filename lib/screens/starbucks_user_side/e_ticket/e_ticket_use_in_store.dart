import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../constants/design_tokens.g.dart';
import '../../../constants/e_ticket_qr.dart';
import '../../../constants/my_colors.dart';
import '../../../core/models/user_ticket.dart';
import '../../../provider/e_ticket_provider.dart';
import '../../../shared/widgets/headers/fixed_header.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import 'main.dart';

/// e チケットの店内利用用の表示画面（チケット名・QR・注意事項）。
///
/// 設計書 0015。チケットは [ticketId]（`user_tickets.id`）で、利用可能なチケットの一覧から引く。
/// 使用済み・期限切れ・見つからない・読み込み失敗のときは、QR を出さずに理由を表示する。
class ETicketUseInStore extends ConsumerWidget {
  const ETicketUseInStore({super.key, required this.ticketId});

  /// 表示するチケットの `user_tickets.id`。クエリが無い・数字でないときは null
  final int? ticketId;

  static String routeName = '/starbucks_eticket_available_use_in_store';

  /// チケット ID を渡すクエリのキー
  static const String ticketIdQueryKey = 'ticketId';

  /// [userTicketId] のチケットを表示する遷移先（クエリで渡す）
  static String locationFor(int userTicketId) => '$routeName?$ticketIdQueryKey=$userTicketId';

  /// 遷移先のクエリ文字列 [rawTicketId] から、チケット ID を取り出す。数字でなければ null
  static int? parseTicketId(String? rawTicketId) => int.tryParse(rawTicketId ?? '');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ticketsAsync = ref.watch(availableTicketsProvider);
    final AvailableTicket? ticket = ticketsAsync.whenOrNull(data: _findTicket);

    return FixedHeaderCommonComponent(
      isLeadingIcon: true,
      icon: const Icon(Icons.close),
      headerText: ticket?.ticketName ?? 'eチケット',
      isFab: false,
      onIconPressed: () {
        if (context.canPop()) {
          context.pop();
        } else {
          context.go(ETicket.routeName);
        }
      },
      body: ticketsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator(color: MyColors.greenButton)),
        error: (error, stack) => const _Message('チケットの読み込みに失敗しました。時間をおいて、もう一度お試しください。'),
        data: (tickets) {
          final found = _findTicket(tickets);
          if (found == null) {
            return const _Message('このチケットは利用できません。利用済みか、見つかりません。');
          }
          if (!found.expiredAt.isAfter(DateTime.now())) {
            return const _Message('このチケットは、利用期限が切れています。');
          }
          return _TicketQr(ticket: found);
        },
      ),
    );
  }

  AvailableTicket? _findTicket(List<AvailableTicket> tickets) {
    for (final ticket in tickets) {
      if (ticket.userTicketId == ticketId) {
        return ticket;
      }
    }
    return null;
  }
}

/// QR を出せないときの理由
class _Message extends StatelessWidget {
  const _Message(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: MyCustomText(
          text: message,
          fontSize: 14,
          textColor: DesignTokens.colorSemanticTextSecondary,
          softwrap: true,
        ),
      ),
    );
  }
}

/// 説明・QR・注意事項
class _TicketQr extends StatelessWidget {
  const _TicketQr({required this.ticket});

  final AvailableTicket ticket;

  @override
  Widget build(BuildContext context) {
    final expiry = DateFormat('yyyy年M月d日').format(ticket.expiredAt);
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 説明（全チケット共通の固定文言）
          const MyCustomText(
            text: 'スターリワードで交換した e チケットです。店頭で、この画面の QR コードをご提示ください。',
            softwrap: true,
          ),
          const SizedBox(height: 20),
          Center(
            child: ETicketQrCode(
              data: buildETicketQrData(userId: ticket.userId, userTicketId: ticket.userTicketId),
            ),
          ),
          // QR と注意事項のあいだの間
          const SizedBox(height: 40),
          const MyCustomText(text: 'ご利用の注意', fontSize: 16, fontWeight: FontWeight.bold),
          const SizedBox(height: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 6,
            children: [
              MyCustomText(text: '・利用期限: $expiry まで', softwrap: true),
              const MyCustomText(text: '・ご利用は 1 回限りです。使用後は「利用済み」タブに移ります。', softwrap: true),
              const MyCustomText(text: '・この画面の QR コードを、他の人に見せたり、画像で共有したりしないでください。', softwrap: true),
            ],
          ),
        ],
      ),
    );
  }
}

/// e チケットの QR コード。
///
/// 大きさと余白は、設計書 0015 の決定（支払い用 QR の 7 割）。読み取りに白い背景が要るので、背景は白にする。
class ETicketQrCode extends StatelessWidget {
  const ETicketQrCode({super.key, required this.data});

  /// QR に入れる値（`buildETicketQrData` の結果）
  final String data;

  @override
  Widget build(BuildContext context) {
    return QrImageView(
      data: data,
      size: eTicketQrSize,
      padding: eTicketQrPadding,
      backgroundColor: Colors.white,
    );
  }
}
