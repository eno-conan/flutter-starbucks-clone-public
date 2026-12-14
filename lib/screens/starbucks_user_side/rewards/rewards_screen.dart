import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../constants/design_tokens.g.dart';
import '../../../constants/my_colors.dart';
import '../../../shared/widgets/headers/fixed_header.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import '../../../shared/widgets/wrap_sliver_to_box_adapter.dart';
import '../star_reward_exchange/main.dart';
import 'components/dialog_star_expiration.dart';
import 'components/member_status_screen.dart';
import 'sections/expiration_stars_section.dart';
import 'sections/history_button_section.dart';

///スターリワードトップ画面
class Rewards extends StatelessWidget {
  const Rewards({super.key});
  static String routeName = '/starbucks_rewards_page';

  @override
  Widget build(BuildContext context) {
    return FixedHeaderCommonComponent(
      isLeadingIcon: true,
      icon: Icon(Icons.arrow_back_ios, color: Colors.white),
      onIconPressed: () {
        context.pop();
      },
      headerText: 'Rewards',
      headerTextColor: Colors.white,
      appBarBackgroundColor: MyColors.relatedRewardsHeaderColor,
      bodyBackgroundColor: MyColors.relatedRewardsHeaderColor,
      isFab: false,
      actions: const [
        MyCustomText(text: 'ご利用ガイド', fontSize: 16, textColor: Colors.white),
        SizedBox(width: 10),
      ],
      body: const Column(children: [_StarRewardPageScrollSection()]),
    );
  }
}

///スクロール可能なセクション
class _StarRewardPageScrollSection extends StatelessWidget {
  const _StarRewardPageScrollSection();

  @override
  Widget build(BuildContext context) {
    return const Expanded(
      child: CustomScrollView(
        slivers: <Widget>[
          _MessageGetStar(),
          _ExchangeStarRewardButton(),
          _ExpirationStarSectionTitle(),
          // 月ごとの情報を表示
          WrapSliverToBoxAdapter(body: Divider(color: MyColors.horizontalDivider, thickness: 0.5)),
          RewardsExpirationDateRetainedStars(),
          RewardsButtonCheckGetExchangeRevocation(), // Star獲得・交換・失効履歴ボタン
          _MemberStatusSectionTitle(), // 会員ステータス
          // _CurrentStarSection()
        ],
      ),
    );
  }
}

/// スターリワード交換ボタン
class _ExchangeStarRewardButton extends StatelessWidget {
  const _ExchangeStarRewardButton();

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      sliver: SliverToBoxAdapter(
        child: Row(
          children: [
            FilledButton(
              // 保有スターは、交換画面が自分で取得する
              onPressed: () => context.push(ExchangeStarReward.routeName),
              style: FilledButton.styleFrom(
                backgroundColor: MyColors.relatedRewardsHeaderColor,
                padding: EdgeInsets.symmetric(horizontal: 15),
                minimumSize: Size(0, 35),
                splashFactory: InkSplash.splashFactory,
              ),
              child: const MyCustomText(text: 'スターリワードに交換', textColor: Colors.white),
            ),
          ],
        ),
      ),
    );
  }
}

/// N円で1pポイントの説明表示欄
class _MessageGetStar extends StatelessWidget {
  const _MessageGetStar();

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: ColoredBox(
        color: DesignTokens.colorSemanticRewardSurface,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 10),
          child: Row(
            mainAxisAlignment: .center,
            children: const [MyCustomText(text: 'お買い物60円(税込)あたり、starが1つたまります。', fontSize: 12)],
          ),
        ),
      ),
    );
  }
}

/// 保有Starの有効期限
class _ExpirationStarSectionTitle extends StatelessWidget {
  const _ExpirationStarSectionTitle();

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      sliver: SliverToBoxAdapter(
        child: Row(
          spacing: 5,
          children: const [
            MyCustomText(
              text: '保有Starの有効期限',
              fontSize: 14,
              fontWeight: FontWeight.bold,
              textColor: DesignTokens.colorSemanticTextSecondary,
            ),
            RewardsIconDialogExpiration(),
          ],
        ),
      ),
    );
  }
}

/// 会員ステータス
class _MemberStatusSectionTitle extends StatelessWidget {
  const _MemberStatusSectionTitle();

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      sliver: SliverToBoxAdapter(
        child: Row(
          spacing: 5,
          children: [
            const MyCustomText(
              text: '会員ステータス',
              fontSize: 14,
              fontWeight: FontWeight.bold,
              textColor: DesignTokens.colorSemanticTextSecondary,
            ),
            GestureDetector(
              onTap: () {
                context.push('${Rewards.routeName}/${StarRewardMemberStatus.routeName}');
              },
              child: Icon(Icons.info_outline),
            ),
          ],
        ),
      ),
    );
  }
}
