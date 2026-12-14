import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../constants/design_tokens.g.dart';
import '../../../../provider/location_state_provider.dart';
import '../../../../provider/nearest_store_provider.dart';
import 'promo_banner_card.dart';

/// ホーム画面の「最寄り店舗」カード
///
/// 現在地から最も近い店舗の名前・住所・距離を出す。ホーム画面から位置情報の許可は求めない
/// （許可は [locationProvider] が持つ。取れていなければ案内文を出す）。
/// タップすると [onOpenStores]（Stores タブへの移動）を呼ぶ。
class NearbyStoreCard extends ConsumerWidget {
  const NearbyStoreCard({super.key, required this.onOpenStores});

  final VoidCallback onOpenStores;

  static const _eyebrow = 'NEARBY STORES';
  static const _buttonLabel = '店舗を探す';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final location = ref.watch(locationProvider);

    // 現在地が無いときは、店舗の問い合わせ自体をしない
    if (location.position == null) {
      return _card(title: location.isLoading ? '最寄りの店舗を探しています' : '位置情報をオンにすると最寄り店舗を表示します');
    }

    return ref
        .watch(nearestStoreProvider)
        .when(
          loading: () => _card(title: '最寄りの店舗を探しています'),
          error: (error, stackTrace) => _card(title: '最寄りの店舗を取得できませんでした'),
          data: (store) {
            if (store == null) {
              return _card(title: '近くの店舗が見つかりません');
            }
            final distance = store.distance;
            return _card(
              title: store.storeName,
              subtitle: [
                if (store.address != null) store.address!,
                if (distance != null && distance > 0) '現在地から${_formatDistance(distance)}',
              ].join('\n'),
            );
          },
        );
  }

  Widget _card({required String title, String? subtitle}) {
    return PromoBannerCard(
      eyebrow: _eyebrow,
      title: title,
      subtitle: subtitle == null || subtitle.isEmpty ? null : subtitle,
      buttonLabel: _buttonLabel,
      onPressed: onOpenStores,
      icon: Icons.place_outlined,
      backgroundColor: DesignTokens.colorSemanticBackgroundSurface,
      foregroundColor: DesignTokens.colorSemanticTextPrimary,
      iconColor: DesignTokens.colorSemanticActionPrimary,
    );
  }
}

/// 距離（km）を「850m」「1.2km」の形にする
String _formatDistance(double km) {
  if (km < 1) {
    return '${(km * 1000).round()}m';
  }
  return '${km.toStringAsFixed(1)}km';
}
