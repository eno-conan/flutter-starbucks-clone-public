import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../constants/design_tokens.g.dart';
import '../../../../core/models/awaiting_pickup_mobileorder.dart';
import '../../../../core/services/logger_service.dart';
import '../../../../provider/auth_state_provider.dart';
import '../../../../provider/repository_providers.dart';
import '../../../../provider/supabase_client_provider.dart';
import '../../../../shared/widgets/dialogs/error_dialog.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';
import '../../mobile_order_pay/mobileorder_tab_container.dart';
import '../../mobile_order_pay/tab_histories/histories_detail.dart';

///Section:モバイルオーダー
class HomeMobileOrderSection extends ConsumerStatefulWidget {
  const HomeMobileOrderSection({super.key});

  @override
  ConsumerState<HomeMobileOrderSection> createState() => _HomeMobileOrderSectionState();
}

class _HomeMobileOrderSectionState extends ConsumerState<HomeMobileOrderSection> {
  bool isLoading = true;
  AwaitingPickupOrder awaitingPickupOrders = AwaitingPickupOrder.empty();

  // 表示の対象になっているユーザー ID。読み込み中に ID が変わったとき、古い結果を捨てる判定に使う
  String? _currentUserId;

  @override
  void initState() {
    super.initState();
    // ユーザー ID が変わったときだけ読み直す（tokenRefreshed は ID が同じなので読み直さない）。
    // 選ぶ値の意味: null = 認証状態がまだ分からない（読み込み中。何もせず空の枠のまま）、
    // '' = 未ログイン、それ以外 = ログイン済みのユーザー ID。
    // 初回にすでにログイン済みなら 1 回読み、未ログインなら問い合わせずに空表示にする（#1303）。
    ref.listenManual(
      authStateProvider.select((auth) => auth.hasValue ? (auth.value?.id ?? '') : null),
      (previous, userId) {
        if (userId != null) {
          _onUserChanged(userId);
        }
      },
      fireImmediately: true,
    );
  }

  void _onUserChanged(String userId) {
    _currentUserId = userId;
    if (userId.isEmpty) {
      setState(() {
        awaitingPickupOrders = AwaitingPickupOrder.empty();
        isLoading = false;
      });
      return;
    }
    _loadData(userId);
  }

  // データを読み込む
  Future<void> _loadData(String userId) async {
    setState(() {
      awaitingPickupOrders = AwaitingPickupOrder.empty();
      isLoading = true;
    });

    try {
      LoggerService.info('ホーム画面：モバイルオーダー情報取得開始');

      // 昨日の日付（今日の00:00:00）を計算
      final now = DateTime.now();
      final yesterday = DateTime(now.year, now.month, now.day);

      // provided_status が pending（未受付）のデータを登録日時の降順で最新1件取得
      final latestOrder = await ref.read(orderRepositoryProvider).getLatestAwaitingOrder();
      // 読み込み中に画面が閉じた・ユーザーが変わったときは、古い結果で上書きしない
      if (!mounted || _currentUserId != userId) {
        return;
      }
      final orders = latestOrder != null ? [latestOrder] : <AwaitingPickupOrder>[];

      setState(() {
        // 最新データが昨日より古い場合は表示しない
        if (orders.isNotEmpty && orders[0].createdAt.isAfter(yesterday)) {
          awaitingPickupOrders = orders[0];
          LoggerService.info('モバイルオーダー情報取得完了: 受取番号=${orders[0].pickupNumber}');
        } else {
          if (orders.isNotEmpty) {
            LoggerService.info('モバイルオーダー情報は昨日より古いため表示しません: ${orders[0].formattedCreatedDate}');
          } else {
            LoggerService.info('受取待ちのモバイルオーダーなし');
          }
        }
        isLoading = false;
      });
    } catch (error) {
      LoggerService.warn('モバイルオーダー情報の取得に失敗しました', error);
      if (!mounted || _currentUserId != userId) {
        return;
      }
      setState(() {
        isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return isLoading
        ? const SizedBox()
        : awaitingPickupOrders.pickupNumber == ''
        ? const _NoOrder()
        : _HasOrder(order: awaitingPickupOrders);
  }
}

///受取前のモバイルオーダーがある場合
class _HasOrder extends StatelessWidget {
  const _HasOrder({required this.order});
  final AwaitingPickupOrder order;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 250,
      child: Container(
        decoration: BoxDecoration(color: Colors.black87),
        child: InkWell(
          splashColor: DesignTokens.colorSemanticStateSplash,
          onTap: () => {},
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 15),
            child: Row(
              mainAxisAlignment: .spaceBetween,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: .start,
                  children: [
                    // タイトルテキスト
                    const MyCustomText(
                      text: 'MOBILE ORDER & PAY',
                      textColor: DesignTokens.colorSemanticTextDisabled,
                      useEnglishFont: true,
                    ),
                    const SizedBox(height: 12.0),
                    // 日本語テキスト
                    Row(
                      spacing: 10,
                      children: [
                        const MyCustomText(text: '受取番号', textColor: Colors.white, fontSize: 14.0),
                        MyCustomText(
                          text: order.pickupNumber,
                          textColor: Colors.white,
                          fontSize: 30.0,
                        ),
                      ],
                    ),
                    const SizedBox(height: 15),
                    const MyCustomText(
                      text: '受取時間 約3～5分後',
                      textColor: Colors.white,
                      fontSize: 14.0,
                    ),
                    const SizedBox(height: 10),
                    MyCustomText(
                      text: order.formattedCreatedDate,
                      textColor: Colors.white,
                      fontSize: 14.0,
                    ),
                    const SizedBox(height: 10),
                    MyCustomText(text: order.storeName, textColor: Colors.white, fontSize: 14.0),
                    const SizedBox(height: 10),
                    _ButtonCheckOrder(order: order),
                  ],
                ),
                const _MobileOrderImage(100),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// オーダー確認ボタン
class _ButtonCheckOrder extends ConsumerWidget {
  const _ButtonCheckOrder({required this.order});

  final AwaitingPickupOrder order;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return FilledButton(
      onPressed: () async {
        // 注文詳細画面へ遷移
        await _navigateToOrderDetail(context, ref);
      },
      style: FilledButton.styleFrom(
        backgroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 15),
        minimumSize: const Size(0, 35),
      ),
      child: const MyCustomText(text: 'オーダーを見る', fontSize: 16.0, fontWeight: FontWeight.w500),
    );
  }

  /// 注文詳細画面へ遷移
  Future<void> _navigateToOrderDetail(BuildContext context, WidgetRef ref) async {
    try {
      final userId = ref.read(supabaseClientProvider).auth.currentUser?.id;

      if (userId == null) {
        if (context.mounted) {
          showErrorDialog(context, 'ログインが必要です。');
        }
        return;
      }

      // Repository経由でユーザーの注文一覧を取得
      final orders = await ref.read(orderRepositoryProvider).getUserOrders(userId);

      if (orders.isNotEmpty) {
        final orderHistory = orders[0];

        if (context.mounted) {
          LoggerService.info('「オーダーを見る」ボタン押下 - 注文履歴詳細画面へ遷移: 受取番号=${order.pickupNumber}');
          context.go(
            '${MobileOrderTabContainer.routeName}${MobileOrderPayTabHistoriesHistoryDetail.routeName}',
            extra: orderHistory,
          );
        }
      } else {
        if (context.mounted) {
          showErrorDialog(context, '注文情報が見つかりませんでした。');
        }
      }
    } catch (e) {
      if (context.mounted) {
        showErrorDialog(context, '注文情報の取得中にエラーが発生しました。：$e');
      }
    }
  }
}

///受取前のモバイルオーダーがない場合
class _NoOrder extends StatelessWidget {
  const _NoOrder();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 250,
      child: Container(
        decoration: BoxDecoration(color: Colors.black87),
        child: InkWell(
          splashColor: DesignTokens.colorSemanticStateSplash,
          onTap: () => {},
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 15, vertical: 15),
            child: Row(
              mainAxisAlignment: .spaceBetween,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // タイトルテキスト
                    MyCustomText(
                      text: 'MOBILE ORDER & PAY',
                      textColor: DesignTokens.colorSemanticTextDisabled,
                    ),
                    SizedBox(height: 12.0),
                    // 日本語テキスト
                    MyCustomText(text: 'レジに並ばず、\nお店で受け取り', textColor: Colors.white, fontSize: 20.0),
                    SizedBox(height: 36.0),
                    _OrderElevatedButton(),
                  ],
                ),
                _MobileOrderImage(150),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// オーダーボタン
class _OrderElevatedButton extends StatelessWidget {
  const _OrderElevatedButton();

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: () {
        LoggerService.info('「オーダーする」ボタン押下 - モバイルオーダータブへ遷移');
        // モバイルオーダーのタブに遷移
        context.go(MobileOrderTabContainer.routeName);
      },
      style: FilledButton.styleFrom(
        backgroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        minimumSize: const Size(0, 35), //垂直方向の余白調整
      ),
      child: const MyCustomText(text: 'オーダーする', fontSize: 16.0, fontWeight: FontWeight.w500),
    );
  }
}

/// 画像
class _MobileOrderImage extends StatelessWidget {
  const _MobileOrderImage(this.width);
  final double width;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: width, // 適切な幅を指定
      child: Image(height: 175, image: AssetImage('assets/starbucks/png/mobile_order.png')),
    );
  }
}
