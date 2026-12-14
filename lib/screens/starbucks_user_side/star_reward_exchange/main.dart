import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../constants/my_colors.dart';
import '../../../constants/supabase_rpcs.dart';
import '../../../core/services/logger_service.dart';
import '../../../provider/service_providers.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import 'widgets/star_reward_exchange_list_scroll_section.dart';

///スターリワード交換候補一覧
///
/// 保有スターは、遷移元から `extra` で受け取らず、画面が自分で取得する
/// （e チケット画面からは `extra` を渡せず、0 と表示されていたため。Issue #1127）。
class ExchangeStarReward extends ConsumerStatefulWidget {
  const ExchangeStarReward({super.key});
  static String routeName = '/starbucks_reward_exchange_list_page';

  @override
  ConsumerState<ExchangeStarReward> createState() => _ExchangeStarRewardState();
}

class _ExchangeStarRewardState extends ConsumerState<ExchangeStarReward> {
  double? _starPoints; // null は未取得（読み込み中または失敗）
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    // initState で ref を使わないため、次のマイクロタスクで取得を始める
    Future.microtask(_loadStarPoints);
  }

  Future<void> _loadStarPoints() async {
    if (!mounted) {
      return;
    }
    setState(() => _hasError = false);
    try {
      // 交換前の残高なので、キャッシュを使わず DB の値を取得する
      final double fetched = await ref
          .read(starPointsCacheServiceProvider)
          .getDataViaFunction(Rpcs.getTotalPointsWithExpirationFlagZero, isForceIgnoreCache: true);
      if (!mounted) {
        return;
      }
      setState(() => _starPoints = fetched);
    } catch (e) {
      LoggerService.warn('交換画面の保有スター取得に失敗しました', e);
      if (!mounted) {
        return;
      }
      setState(() => _hasError = true);
    }
  }

  // 交換後は古い残高を出さないよう、未取得に戻してから取り直す（取得した値はキャッシュにも入る）
  Future<void> _reloadStarPoints() async {
    if (!mounted) {
      return;
    }
    setState(() => _starPoints = null);
    await _loadStarPoints();
  }

  @override
  Widget build(BuildContext context) {
    final double? starPoints = _starPoints;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: MyColors.relatedRewardsHeaderColor,
        leading: IconButton(
          icon: const Icon(Icons.close, color: Colors.white),
          tooltip: '閉じる',
          onPressed: () => context.pop(),
        ),
      ),
      body: Column(
        children: [
          const _Header(),
          if (starPoints != null)
            ExchangeStarRewardScrollSection(starPoints: starPoints, onExchanged: _reloadStarPoints)
          else if (_hasError)
            Expanded(child: _LoadError(onRetry: _loadStarPoints))
          else
            const Expanded(
              child: Center(child: CircularProgressIndicator(color: MyColors.darkGreenButton)),
            ),
        ],
      ),
    );
  }
}

// 保有スターを取得できなかったときの表示（0 と誤って表示しないため）
class _LoadError extends StatelessWidget {
  const _LoadError({required this.onRetry});
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MyCustomText(text: '保有Starを取得できませんでした', softwrap: true),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: onRetry,
            style: OutlinedButton.styleFrom(
              foregroundColor: MyColors.darkGreenButton,
              side: const BorderSide(color: MyColors.darkGreenButton),
            ),
            child: const MyCustomText(text: '再読み込み', textColor: MyColors.darkGreenText),
          ),
        ],
      ),
    );
  }
}

///ヘッダー
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 5),
      color: MyColors.relatedRewardsHeaderColor,
      child: const MyCustomText(text: 'スター リワード 交換', fontSize: 28, textColor: Colors.white),
    );
  }
}
