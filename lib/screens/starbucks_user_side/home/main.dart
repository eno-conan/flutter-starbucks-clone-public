import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../constants/design_tokens.g.dart';
import '../../../constants/supabase_rpcs.dart';
import '../../../core/services/logger_service.dart';
import '../../../provider/auth_state_provider.dart';
import '../../../provider/connectivity_check_provider.dart';
import '../../../provider/service_providers.dart';
import '../../../provider/supabase_client_provider.dart';
import '../../../shared/helpers/launch_url.dart';
import '../../../shared/helpers/timezone_util.dart';
import '../../../shared/widgets/auth_state_fab.dart';
import '../../../shared/widgets/dialogs/app_dialog.dart';
import '../../../shared/widgets/dialogs/offline_dialog.dart';
import '../../../shared/widgets/dialogs/passkey_registration_prompt.dart';
import '../../../shared/widgets/offline.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import '../map/main.dart';
import 'widgets/mobileorder.dart';
import 'widgets/navigation_bar.dart';
import 'widgets/nearby_store_card.dart';
import 'widgets/new_product.dart';
import 'widgets/promo_banner_card.dart';
import 'widgets/star_reward.dart';
import 'widgets/time_limited_widget.dart';

// https://karthikponnam.medium.com/custom-scroll-view-in-flutter-a-guide-f0b57226fc5d
/// スタバのアプリなどにみられるヘッダー部分の折りたたみ
/// ホーム画面
class Home extends ConsumerStatefulWidget {
  const Home({super.key});
  static String routeName = '/starbucks_top_page';

  @override
  ConsumerState<Home> createState() => _HomeState();
}

class _HomeState extends ConsumerState<Home> {
  StreamSubscription<AuthState>? _signedInSubscription;

  @override
  void initState() {
    super.initState();
    // 非同期処理を別メソッドに移動し、initState内で呼び出す
    _initializeData();
    _listenSignedIn();
  }

  /// ログインが成功したときだけ、パスキー登録を提案する
  ///
  /// 提案の起点は「ログインの成功」であって「ホーム画面を開いたこと」ではない。
  /// 保存済みセッションでアプリを起動した場合は `initialSession` が届くだけで
  /// `signedIn` は届かないため、起動のたびにダイアログが出ることはない。
  /// 認証状態そのもの（`authStateProvider`）を起点にすると、トークン更新や
  /// ユーザー情報の更新でも発火してしまうため、イベントの種類で絞る。
  ///
  /// ログイン手段（メールアドレス・パスワード / パスキー / 外部ブラウザを経由する
  /// Google 認証）を問わず `signedIn` が発火する。このストリームは過去のイベントを
  /// 再生するので、ログインの後にホーム画面が生成された場合も取りこぼさない。
  /// 提案してよいかの判定（端末対応・断られた履歴・登録済みかどうか）と、
  /// 同一起動での重複防止は呼び出し先が持つ。
  void _listenSignedIn() {
    final supabase = ref.read(supabaseClientProvider);
    _signedInSubscription = supabase.auth.onAuthStateChange
        .where((data) => data.event == AuthChangeEvent.signedIn && data.session != null)
        .listen((_) {
          // 画面遷移中に重ねてダイアログを出さないよう、描画の完了後に出す
          WidgetsBinding.instance.addPostFrameCallback((_) {
            _promptPasskeyRegistration();
          });
        });
  }

  Future<void> _promptPasskeyRegistration() async {
    if (!mounted) {
      return;
    }
    await maybePromptPasskeyRegistration(context, ref);
  }

  // 非同期処理を行う別メソッド
  Future<void> _initializeData() async {
    // initialAuthStateProvider を使用
    final authAsync = ref.read(initialAuthStateProvider);
    if (authAsync.hasValue) {
      final user = authAsync.value;
      if (user != null) {
        await _getStarPoints();
      }
    }
  }

  Future<void> _getStarPoints() async {
    final starPointsCacheService = ref.read(starPointsCacheServiceProvider);
    starPointsCacheService.refreshData(Rpcs.getTotalPointsWithExpirationFlagZero);
  }

  @override
  void dispose() {
    _signedInSubscription?.cancel();
    super.dispose();
  }

  String _getGreeting() {
    // 現在のUTC時刻を取得
    final now = DateTime.now().toUtc();

    // ローカル時刻に変換
    final localTime = TimezoneUtil.toLocalTime(now);
    final hour = localTime.hour;

    if (hour >= 5 && hour < 10) {
      return 'おはようございます';
    } else if (hour >= 10 && hour < 17) {
      return 'こんにちは';
    } else {
      return 'こんばんは';
    }
  }

  @override
  Widget build(BuildContext context) {
    final nwConnectivity = ref.watch(connectivityCheckProvider);
    nwConnectivity.when(
      loading: () {
        return SizedBox();
      },
      error: (error, stackTrace) {
        return const OfflinePage();
      },
      data: (data) {
        if (data[0] == ConnectivityResult.none) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            showOfflineDialog(context);
          });
        }
      },
    );
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) {
          return;
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: NestedScrollView(
            headerSliverBuilder: (BuildContext context, bool innerBoxIsScrolled) {
              return <Widget>[
                _SliverAppBar(greeting: _getGreeting()),
                const _PinnedNavigationBar(),
              ];
            },
            body: const _MainContent(),
          ),
        ),
        floatingActionButton: const SignupSignInFloatingActionButton(),
      ),
    );
  }
}

class _SliverAppBar extends StatelessWidget {
  const _SliverAppBar({required this.greeting});
  final String greeting;

  @override
  Widget build(BuildContext context) {
    return SliverAppBar(
      key: const ValueKey('top_page_sliver_app_bar'),
      automaticallyImplyLeading: false,
      backgroundColor: Colors.white,
      expandedHeight: 100, // Set the height of the header when expanded
      title: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
        child: MyCustomText(text: greeting, fontSize: 28, fontWeight: FontWeight.bold),
      ),
      titleSpacing: 0,
    );
  }
}

class _PinnedNavigationBar extends StatelessWidget {
  const _PinnedNavigationBar();

  @override
  Widget build(BuildContext context) {
    return SliverPersistentHeader(
      pinned: true,
      delegate: _SliverPersistentHeaderDelegate(
        child: const RepaintBoundary(child: HomeNavigationSection()),
        minHeight: 60.0,
        maxHeight: 60.0,
      ),
    );
  }
}

class _MainContent extends ConsumerWidget {
  const _MainContent();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // ネットワーク接続状況に応じた表示
    final nwConnectivity = ref.watch(connectivityCheckProvider);
    // オフラインのときは、店舗の問い合わせが必ず失敗する「最寄り店舗」カードを出さない
    final isOffline = nwConnectivity.value?.first == ConnectivityResult.none;

    return CustomScrollView(
      slivers: [
        SliverList(
          delegate: SliverChildListDelegate([
            RepaintBoundary(
              child: nwConnectivity.when(
                loading: () {
                  return SizedBox();
                },
                error: (error, stackTrace) {
                  return const OfflinePage();
                },
                data: (data) {
                  if (data[0] == ConnectivityResult.none) {
                    return const OfflinePage();
                  } else {
                    return HomeStarRewardSection();
                  }
                },
              ),
            ),
            const RepaintBoundary(child: TimeLimitedWidget()),
            const RepaintBoundary(child: HomeMobileOrderSection()),
            const RepaintBoundary(child: HomeNewProductSection()),
            PromoBannerCard(
              eyebrow: "WHAT'S NEW",
              title: 'Online Store Lineup',
              buttonLabel: 'もっと見る',
              onPressed: () => _openExternalUrl(context, _onlineStoreUrl),
              icon: Icons.shopping_bag_outlined,
              backgroundColor: DesignTokens.colorSemanticBackgroundInverse,
              foregroundColor: DesignTokens.colorSemanticTextOnInverse,
              iconColor: DesignTokens.colorSemanticTextOnInverse,
            ),
            PromoBannerCard(
              eyebrow: 'STARBUCKS EGIFT',
              title: 'LINEやSNSで\n500円から贈れる\nドリンクチケット',
              buttonLabel: 'eGiftを贈る',
              onPressed: () => _openExternalUrl(context, _eGiftUrl),
              icon: Icons.local_cafe_outlined,
              backgroundColor: DesignTokens.colorBrandGreenLight,
              foregroundColor: DesignTokens.colorSemanticTextPrimary,
              iconColor: DesignTokens.colorSemanticActionPrimary,
            ),
            PromoBannerCard(
              eyebrow: 'DIGITAL STARBUCKS CARD GIFT',
              title: 'メールやSNSで贈る\nデジタルタイプの\nスターバックス カード',
              buttonLabel: 'Digital Cardを贈る',
              onPressed: () => _openExternalUrl(context, _digitalCardGiftUrl),
              icon: Icons.card_giftcard,
              backgroundColor: DesignTokens.colorBrandStarbucksGreen,
              foregroundColor: DesignTokens.colorSemanticTextOnInverse,
              iconColor: DesignTokens.colorSemanticTextOnInverse,
            ),
            PromoBannerCard(
              title: 'セキュリティ強化のため\n設定をお願いします',
              buttonLabel: '設定する',
              onPressed: () => _showTwoFactorMaintenanceDialog(context),
              icon: Icons.lock_outline,
              backgroundColor: DesignTokens.colorSemanticBackgroundCanvas,
              foregroundColor: DesignTokens.colorSemanticTextPrimary,
              iconColor: DesignTokens.colorSemanticActionPrimary,
            ),
            if (!isOffline) NearbyStoreCard(onOpenStores: () => context.go(Store.routeName)),
          ]),
        ),
      ],
    );
  }
}

// ホーム画面の案内カードから開く公式サイトの URL
const _onlineStoreUrl = 'https://www.starbucks.co.jp/onlinestore/';
const _eGiftUrl = 'https://gift.starbucks.co.jp/';
const _digitalCardGiftUrl = 'https://www.starbucks.co.jp/dscgift/';

/// 外部サイトを開く。開けなかったときは、画面で知らせる
Future<void> _openExternalUrl(BuildContext context, String url) async {
  LoggerService.info('ホームの案内カードから外部サイトを開く: $url');
  try {
    await launchURL(Uri.parse(url));
  } catch (error) {
    LoggerService.warn('外部サイトを開けませんでした: $url', error);
    if (!context.mounted) {
      return;
    }
    await showAppAlertDialog(context, title: 'ページを開けませんでした', message: '時間をおいてもう一度お試しください。');
  }
}

/// 2 段階認証の設定は準備中のため、メンテナンス中として知らせる
Future<void> _showTwoFactorMaintenanceDialog(BuildContext context) {
  LoggerService.info('ホームの 2 段階認証カードをタップ（メンテナンス中の案内を表示）');
  return showAppAlertDialog(
    context,
    title: 'ただいまメンテナンス中です',
    message: '2段階認証の設定は現在ご利用いただけません。しばらくしてからもう一度お試しください。',
  );
}

///固定表示
class _SliverPersistentHeaderDelegate extends SliverPersistentHeaderDelegate {
  _SliverPersistentHeaderDelegate({
    required this.child,
    required this.minHeight,
    required this.maxHeight,
  });
  final Widget child;
  final double minHeight;
  final double maxHeight;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    return SizedBox.expand(child: child);
  }

  @override
  double get maxExtent => maxHeight;

  @override
  double get minExtent => minHeight;

  @override
  bool shouldRebuild(_SliverPersistentHeaderDelegate oldDelegate) {
    return maxHeight != oldDelegate.maxHeight ||
        minHeight != oldDelegate.minHeight ||
        child != oldDelegate.child;
  }
}
