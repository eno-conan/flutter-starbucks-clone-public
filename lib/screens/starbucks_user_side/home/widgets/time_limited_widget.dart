import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../constants/design_tokens.g.dart';
import '../../../../provider/auth_state_provider.dart';
import '../../../../provider/service_providers.dart';

/// 期間限定表示ウィジェット
/// Star Dashなどのキャンペーンコンテンツを期間限定で表示する
class TimeLimitedWidget extends ConsumerWidget {
  const TimeLimitedWidget({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // ユーザー ID が変わったときだけ判定し直す（tokenRefreshed では ID が同じなので再問い合わせしない）。
    // 前提: 親が const で置いている（home/main.dart）。親が const でなくなると、親の再描画のたびに問い合わせが走る。
    // Service 側の未ログイン判定とは役割が違う: ここは「いつ判定し直すか」、Service は「未ログインで問い合わせない」。
    final userId = ref.watch(authStateProvider.select((auth) => auth.value?.id));
    if (userId == null) {
      return const SizedBox.shrink();
    }

    final campaignService = ref.read(campaignServiceProvider);
    return FutureBuilder<bool>(
      key: ValueKey(userId),
      future: campaignService.isCampaignActive('september_campaign_2025'),
      builder: (context, snapshot) {
        // ローディング中やエラー時は非表示
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const SizedBox.shrink();
        }

        final isActive = snapshot.data ?? false;
        return isActive ? const _StarDashDisplay() : const SizedBox.shrink();
      },
    );
  }
}

// Star Dash表示コンテンツ（プライベート）
class _StarDashDisplay extends StatelessWidget {
  const _StarDashDisplay();

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      padding: const .all(16),
      decoration: BoxDecoration(
        color: Colors.amber[50],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.amber, width: 2),
      ),
      child: Column(
        crossAxisAlignment: .start,
        children: [
          Row(
            children: const [
              Icon(Icons.star, color: Colors.amber, size: 24),
              SizedBox(width: 8),
              Text(
                'Star Dash',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                  color: DesignTokens.colorSemanticTextPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text('期間限定のスターダッシュキャンペーン開催中！', style: TextStyle(fontSize: 14, color: Colors.grey[700])),
        ],
      ),
    );
  }
}
