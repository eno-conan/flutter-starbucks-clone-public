import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../app/launcher.dart';
import '../../../constants/design_tokens.g.dart';
import '../../../constants/my_colors.dart';
import '../../../constants/route_paths.dart';
import '../../../core/models/store_order.dart';
import '../../../core/services/logger_service.dart';
import '../../../provider/auth_state_provider.dart';
import '../../../provider/repository_providers.dart';
import '../../../provider/service_providers.dart';
import '../../../provider/store_account_provider.dart';
import '../../../provider/store_admin_provider.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import '../../starbucks_user_side/signin/login.dart';
import '../setting/main.dart';
import 'order_detail.dart';
import 'widgets/order_status_badge.dart';

//　店舗側のオーダー一覧
class StoreSideOrderList extends ConsumerStatefulWidget {
  const StoreSideOrderList({super.key});

  static String routeName = RoutePaths.storeSideOrderList;

  @override
  ConsumerState<StoreSideOrderList> createState() => _StoreSideOrderListState();
}

class _StoreSideOrderListState extends ConsumerState<StoreSideOrderList> {
  bool isLoading = true;
  List<StoreOrder> orderList = [];

  /// ログイン中のユーザー ID。未ログインは null。
  String? _userId;

  /// ログイン中のユーザーが店舗アカウント（`store_profiles` に紐づく）か。
  /// 店舗アカウントでないと、注文は取得せず、利用できない旨を出す。
  bool _isStoreAccount = true;

  /// ログイン中のユーザーが管理者か。管理者は `store_profiles` を持たず、注文は取得しない。
  bool _isAdmin = false;

  bool _isInitialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // initState では ref を使えないため、最初の 1 回だけここで行う
    if (!_isInitialized) {
      _isInitialized = true;
      _userId = ref.read(authServiceProvider).checkUserLoginStatus();
      _isAdmin = ref.read(isStoreAdminProvider);
      _loadData();
    }
  }

  /// 認証状態が変わったとき（ログイン画面からの復帰・ログアウト）に、表示を最新にする。
  ///
  /// ログイン画面は context.go で戻るため、この画面は作り直されない。
  /// ユーザー ID が変わったときだけ反映し、トークン更新などの同じ状態では何もしない。
  void _onAuthStateChanged(AsyncValue<User?>? previous, AsyncValue<User?> next) {
    if (!next.hasValue) {
      return;
    }
    final userId = next.value?.id;
    if (userId == _userId) {
      return;
    }
    setState(() {
      _userId = userId;
      isLoading = true;
    });
    _loadData();
  }

  Future<void> _loadData() async {
    final userId = _userId;
    if (userId == null) {
      setState(() {
        orderList = [];
        _isStoreAccount = true;
        isLoading = false;
      });
      return;
    }
    // 認証状態の最初の値が届く前は、管理者かどうか分からない。届いてから判定する
    // （先に店舗の問い合わせをすると、管理者でも注文の取得が走ってしまう）
    await _waitForAuthState();
    if (!mounted || _userId != userId) {
      return;
    }
    _isAdmin = ref.read(isStoreAdminProvider);
    if (_isAdmin) {
      // 管理者は店舗の注文を見ない。店舗かどうかの問い合わせも、注文の取得もしない
      setState(() {
        orderList = [];
        isLoading = false;
      });
      return;
    }
    try {
      final isStoreAccount = await ref.read(isStoreAccountProvider(userId).future);
      final orders = isStoreAccount
          ? await ref.read(storeOrderRepositoryProvider).getStoreOrders(userId)
          : <StoreOrder>[];
      // 待っている間にユーザーが変わった（ログアウトなど）ときは、古い結果を反映しない
      if (!mounted || _userId != userId) {
        return;
      }
      setState(() {
        orderList = orders;
        _isStoreAccount = isStoreAccount;
        isLoading = false;
      });
    } catch (e) {
      LoggerService.warn('店舗側の注文一覧の取得に失敗しました', e);
      if (!mounted || _userId != userId) {
        return;
      }
      setState(() {
        isLoading = false;
      });
    }
  }

  /// 認証状態の最初の値を待つ。すでに届いていれば、すぐ戻る。
  Future<void> _waitForAuthState() async {
    if (!ref.read(authStateProvider).isLoading) {
      return;
    }
    try {
      await ref.read(authStateProvider.future);
    } catch (e) {
      LoggerService.warn('認証状態の取得に失敗しました', e);
    }
  }

  /// 注文の詳細を開く。更新して戻ってきたとき（true）は、一覧を再取得する。
  Future<void> _openDetail(StoreOrder order) async {
    final updated = await context.push<bool>(StoreSideOrderDetail.routeName, extra: order);
    if ((updated ?? false) && mounted) {
      await _loadData();
    }
  }

  @override
  Widget build(BuildContext context) {
    // ログイン画面からの復帰・ログアウト・セッション切れに、表示を合わせる
    ref.listen(authStateProvider, _onAuthStateChanged);
    // 認証状態が届くのが遅れても、管理者なら注文を消して案内に切り替える
    ref.listen(isStoreAdminProvider, (previous, next) {
      if (next == _isAdmin) {
        return;
      }
      setState(() {
        _isAdmin = next;
        isLoading = true;
      });
      _loadData();
    });

    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) {
          return;
        }
        // ランチャー画面に戻る。ログイン済みの一般ユーザーも、ホームへ進めず留める
        context.go(LauncherPage.routeName, extra: {LauncherPage.stayOnLauncherExtraKey: true});
      },
      child: Scaffold(
        appBar: AppBar(
          scrolledUnderElevation: 0, //背景色が灰色になるのを防ぐオプション
          backgroundColor: Colors.transparent,
          automaticallyImplyLeading: false,
          actions: [
            // 設定（ログアウト）は、ログイン中だけ出す。利用者側の歯車と同じ位置・アイコン
            if (_userId != null)
              IconButton(
                icon: const Icon(Icons.settings_outlined),
                tooltip: '設定',
                onPressed: () => context.push(StoreSideSetting.routeName),
              ),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: isLoading
                ? const CircularProgressIndicator(color: MyColors.circularProgressIndicatorColor)
                : _buildOrderList(),
          ),
        ),
      ),
    );
  }

  Widget _buildOrderList() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      child: Column(
        children: [
          const SizedBox(height: 30),
          const MyCustomText(text: '注文一覧', fontSize: 32),
          const SizedBox(height: 10),
          MyCustomText(
            text: orderList.isNotEmpty ? '対象店舗：${orderList[0].storeName}' : '',
            fontSize: 20,
          ),
          const SizedBox(height: 5),
          if (_userId == null) const ButtonLogin(),
          const SizedBox(height: 10),
          if (orderList.isNotEmpty)
            Expanded(
              child: ListView.builder(
                itemCount: orderList.length,
                itemBuilder: (context, index) =>
                    _OrderCard(order: orderList[index], onTap: () => _openDetail(orderList[index])),
              ),
            )
          else if (_userId == null)
            const _StatusMessage(text: 'ログインは済んでいますか？')
          else if (_isAdmin)
            const _StatusMessage(text: '管理者アカウントです。右上の設定から店舗アカウントを追加できます')
          else if (!_isStoreAccount)
            const _StatusMessage(
              text: 'このアカウントは店舗側では利用できません',
              detail: '店舗のアカウントでログインしてください。右上の設定からログアウトできます。',
            )
          else
            const _StatusMessage(text: '現在、注文はありません'),
        ],
      ),
    );
  }
}

// 注文一覧の1件分のカード。押すと詳細へ進む
class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.order, required this.onTap});

  final StoreOrder order;
  final VoidCallback onTap;

  /// 今日の注文は時刻だけ、今日でなければ日付（M/d）も付ける
  String get _orderTimeText {
    final now = DateTime.now();
    final createdAt = order.createdAt;
    final isToday =
        createdAt.year == now.year && createdAt.month == now.month && createdAt.day == now.day;
    return DateFormat(isToday ? 'HH:mm' : 'M/d HH:mm').format(createdAt);
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      color: DesignTokens.colorSemanticBackgroundSurface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        side: const BorderSide(color: MyColors.greenButton),
        borderRadius: BorderRadius.circular(10.0),
      ),
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(10.0),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const MyCustomText(text: '受取番号', fontSize: 14),
                    MyCustomText(text: order.pickupNumber, fontSize: 30),
                    const SizedBox(height: 8),
                    MyCustomText(
                      text: '注文時刻 $_orderTimeText',
                      fontSize: 14,
                      textColor: DesignTokens.colorSemanticTextSecondary,
                    ),
                    MyCustomText(text: '${order.totalItemCount} 点', fontSize: 16),
                  ],
                ),
              ),
              OrderStatusBadge(status: order.providedStatus),
            ],
          ),
        ),
      ),
    );
  }
}

// 注文一覧の状態（未ログイン・利用不可・注文なし）を伝えるメッセージ
class _StatusMessage extends StatelessWidget {
  const _StatusMessage({required this.text, this.detail});
  final String text;
  final String? detail;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        const SizedBox(height: 30),
        MyCustomText(
          text: text,
          fontSize: 20,
          fontWeight: FontWeight.w500,
          textColor: Colors.black,
          softwrap: true,
        ),
        if (detail != null) ...[
          const SizedBox(height: 10),
          MyCustomText(
            text: detail!,
            fontSize: 14,
            textColor: DesignTokens.colorSemanticTextSecondary,
            softwrap: true,
          ),
        ],
      ],
    );
  }
}

/// 未ログインのときに出す「ログイン」ボタン。ログイン画面へ進む。
///
/// 固定のアカウントでは入らず、ログイン画面で本人が認証する（店舗側では Google は出さない）。
/// ログインに成功すると、ログイン画面が context.go で店舗側の注文一覧へ戻す。
/// 戻っても、下にあった注文一覧は作り直されないため、表示の更新は、注文一覧が
/// 認証状態の変化（ref.listen）に追従して行う。
class ButtonLogin extends StatelessWidget {
  const ButtonLogin({super.key});

  /// ログイン画面のパス。ログイン後に、店舗側の注文一覧へ戻す。
  ///
  /// ランチャー画面の「店舗」アイコン（未ログイン）も、同じ行き先を使う（注文一覧を挟まずに進むため）。
  static final String loginLocation = Uri(
    path: LoginPage.routeName,
    queryParameters: {LoginPage.redirectQueryKey: StoreSideOrderList.routeName},
  ).toString();

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: () => context.push<void>(loginLocation),
      style: FilledButton.styleFrom(
        backgroundColor: MyColors.greenButton,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        minimumSize: const Size(0, 50),
      ),
      child: const MyCustomText(
        text: 'ログイン',
        fontSize: 16.0,
        fontWeight: FontWeight.w500,
        textColor: Colors.white,
      ),
    );
  }
}
