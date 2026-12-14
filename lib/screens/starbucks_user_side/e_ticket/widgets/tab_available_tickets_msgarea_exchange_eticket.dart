import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../constants/design_tokens.g.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';
import '../../star_reward_exchange/main.dart';

///メッセージエリア
class ETicketTabAvailableTicketsMsgareaExchangeEticket extends StatelessWidget {
  const ETicketTabAvailableTicketsMsgareaExchangeEticket({super.key});

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      key: const ValueKey('eticket-available-message'),
      child: Container(
        // 文言が折り返しても収まるよう、高さは下限だけを決める
        constraints: BoxConstraints(minHeight: MediaQuery.sizeOf(context).height * 0.06),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        color: DesignTokens.colorBrandHouseGreen,
        child: Row(
          children: [
            const Expanded(
              child: MyCustomText(
                text: 'eTicketに交換できるStarがあります。',
                textColor: Colors.white,
                softwrap: true,
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                elevation: 0,
                backgroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 15.0),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32.0)),
              ),
              onPressed: () {
                context.push(ExchangeStarReward.routeName);
              },
              child: const MyCustomText(
                text: '交換する',
                fontSize: 14.0,
                fontWeight: FontWeight.bold,
                textColor: DesignTokens.colorSemanticTextOnInverseMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
