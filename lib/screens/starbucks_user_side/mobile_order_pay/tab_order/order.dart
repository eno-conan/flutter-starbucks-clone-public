import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../constants/my_colors.dart';
import '../../../../constants/order_limits.dart';
import '../../../../core/models/card_model.dart';
import '../../../../core/models/cart.dart';
import '../../../../core/models/cart_detail.dart';
import '../../../../core/models/user_nickname.dart';
import '../../../../core/services/logger_service.dart';
import '../../../../provider/auth_state_provider.dart';
import '../../../../provider/connectivity_check_provider.dart';
import '../../../../provider/last_order_completion_provider.dart';
import '../../../../provider/nickname_dialog_state_provider.dart';
import '../../../../provider/repository_providers.dart';
import '../../../../provider/supabase_client_provider.dart';
import '../../../../shared/widgets/dialogs/init_nickname_dialog.dart';
import '../../../../shared/widgets/dialogs/nickname_action_bottom_sheet.dart';
import '../../../../shared/widgets/dialogs/nickname_dialog.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';
import 'order/additional_sections.dart';
import 'order/conversational_order_entry_section.dart';
import 'order/product_sections.dart';
import 'order/store_pickup_sections.dart';
import 'order/total_payment_sections.dart';

/// モバイルオーダートップ画面
class MobileOrderPayTabOrder extends ConsumerStatefulWidget {
  const MobileOrderPayTabOrder({super.key, required this.onRefreshOrders, this.isVisible = false});
  final Future<void> Function() onRefreshOrders;
  final bool isVisible; // タブの可視性を追加

  @override
  ConsumerState<MobileOrderPayTabOrder> createState() => _MobileOrderPayTabOrderState();
}

class _MobileOrderPayTabOrderState extends ConsumerState<MobileOrderPayTabOrder>
    with WidgetsBindingObserver {
  bool _isInitialized = false;
  bool _isLoading = true;

  // ニックネーム情報
  UserNickname? nickname;
  // カード情報
  CardModel? cardData;
  // カート情報
  Cart? cartData;
  // カート詳細情報
  List<CartDetail>? cartDetailsData;

  // 計算結果格納
  int? _totalAmountExcludingTax;
  int? _totalTax;
  int? _totalAmountIncludingTax;

  @override
  void initState() {
    super.initState();
    _isInitialized = true;
    // 二重表示の原因（タブの作り直し）を特定するため、生成と破棄を記録する
    LoggerService.info('オーダータブを生成: isVisible=${widget.isVisible}');

    // データ取得完了後にダイアログをチェック
    _fetchInitialData().then((_) {
      // mounted チェックはここだけ（Futureが完了した時点）
      if (!mounted) {
        return;
      }

      if (widget.isVisible) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          // この時点では必ずmountedなので、mountedチェックは不要
          _checkAndShowNicknameDialog('initState');
        });
      }
    });
  }

  @override
  void dispose() {
    LoggerService.info('オーダータブを破棄');
    super.dispose();
  }

  @override
  void didUpdateWidget(MobileOrderPayTabOrder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isInitialized) {
      _fetchInitialData().then((_) {
        // mounted チェックはここだけ（Futureが完了した時点）
        if (!mounted) {
          return;
        }

        // タブの可視性が変更された場合にニックネームダイアログをチェック
        if (widget.isVisible && !oldWidget.isVisible) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            // この時点では必ずmountedなので、mountedチェックは不要
            _checkAndShowNicknameDialog('didUpdateWidget');
          });
        }
      });
    }
  }

  // 計算メソッドを追加
  void _calculateTotals() {
    if (cartDetailsData != null && cartData != null) {
      _totalAmountExcludingTax = CartDetail.calculateTotalSubtotalSafeAsInt(cartDetailsData);
      _totalTax = (_totalAmountExcludingTax! * cartData!.getTaxRate()).toInt();
      _totalAmountIncludingTax = _totalAmountExcludingTax! + _totalTax!;
    } else {
      _totalAmountExcludingTax = null;
      _totalTax = null;
      _totalAmountIncludingTax = null;
    }
  }

  Future<void> _fetchInitialData() async {
    setState(() {
      _isLoading = true;
    });

    final userId = ref.read(supabaseClientProvider).auth.currentUser?.id;

    if (userId == null) {
      if (kDebugMode) {
        debugPrint('Error: ユーザーが認証されていません');
      }
      setState(() {
        _isLoading = false;
      });
      return;
    }

    // 並列実行で高速化
    final results = await Future.wait([
      _fetchNickname(userId),
      _fetchCardData(),
      _fetchCartData(userId),
    ]);

    if (!mounted) {
      return;
    }

    setState(() {
      nickname = results[0] as UserNickname?;
      cardData = results[1] as CardModel?;

      final cartResult = results[2]! as Map<String, dynamic>;
      final cartInfo = cartResult['cartInfo'] as Map<String, dynamic>?;
      final cartDetails = cartResult['cartDetails'] as List<CartDetail>;

      if (cartInfo == null || cartInfo.isEmpty) {
        cartData = null;
        cartDetailsData = null;
      } else {
        cartData = Cart.fromJson(cartInfo);
        cartDetailsData = cartDetails;
      }

      _calculateTotals();
      _isLoading = false;
    });
  }

  // 各データ取得を独立した関数に分離
  Future<UserNickname?> _fetchNickname(String userId) async {
    try {
      return await ref.read(nicknameRepositoryProvider).getUserNickname(userId);
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error fetching nickname: $e');
      }
      return null;
    }
  }

  Future<CardModel?> _fetchCardData() async {
    try {
      return await ref.read(cardRepositoryProvider).getMainCard();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error fetching card data: $e');
      }
      return null;
    }
  }

  /// ニックネームダイアログの表示チェック
  ///
  /// [source] は呼び出し元の識別用（二重表示の経路をログから特定するため）。
  Future<void> _checkAndShowNicknameDialog(String source) async {
    // ニックネームが既に登録されている場合は表示しない
    if (_hasNickname) {
      return;
    }

    // 注文完了後30秒間はダイアログを表示しない
    final lastOrderCompletion = ref.read(lastOrderCompletionProvider.notifier);
    if (!lastOrderCompletion.hasElapsedSince()) {
      return;
    }

    // 認証中・認証エラー・未ログインのときは表示しない
    final user = ref.read(authStateProvider).value;
    if (user == null) {
      return;
    }

    // 接続状態が未取得・オフラインのときは表示しない
    final connectivityResults = ref.read(connectivityCheckProvider).value;
    if (connectivityResults == null ||
        connectivityResults.every((result) => result == ConnectivityResult.none)) {
      return;
    }

    final dialogNotifier = ref.read(nicknameDialogProvider.notifier);

    // 「次回から表示しない」は端末に保存してあるため、判定の前に読み込む
    await dialogNotifier.loadDontShowAgain(user.id);

    // await の間にタブが破棄された・ニックネームが登録された場合は表示しない
    if (!mounted || _hasNickname) {
      return;
    }
    if (ref.read(nicknameDialogProvider).dontShowAgain) {
      return;
    }

    // 既に開いているときは重ねて開かない。判定と記録を同期的に行うため、
    // 複数の経路から同時に呼ばれても表示できるのは1回だけ
    if (!dialogNotifier.tryBeginShowing()) {
      LoggerService.info('ニックネームダイアログは表示中のためスキップ: source=$source');
      return;
    }

    // 初回は showInitNickNameModal、2回目以降は showNickNameModal
    final Future<void> closed;
    if (ref.read(nicknameDialogProvider).hasShownInitDialog) {
      closed = showNickNameModal(
        context,
        onNicknameUpdated: _refreshNicknameData,
        nicknameRepository: ref.read(nicknameRepositoryProvider),
        supabaseClient: ref.read(supabaseClientProvider),
      );
    } else {
      dialogNotifier.markInitDialogShown();
      closed = showInitNickNameModal(
        context,
        onNicknameUpdated: _refreshNicknameData,
        onDontShowAgainChecked: () {
          dialogNotifier.setDontShowAgain(user.id, value: true);
        },
        nicknameRepository: ref.read(nicknameRepositoryProvider),
        supabaseClient: ref.read(supabaseClientProvider),
      );
    }
    LoggerService.info('ニックネームダイアログを表示: source=$source');

    // 画面が破棄されても閉じた記録は必要なので、ref ではなく Notifier を直接使う
    await closed.whenComplete(dialogNotifier.finishShowing);
  }

  bool get _hasNickname => nickname != null && nickname!.nickName.isNotEmpty;

  // ニックネーム情報のみを再取得するメソッドを追加
  Future<void> _refreshNicknameData() async {
    final userId = ref.read(supabaseClientProvider).auth.currentUser?.id;

    if (userId == null) {
      return;
    }

    try {
      final result = await ref.read(nicknameRepositoryProvider).getUserNickname(userId);

      if (mounted) {
        setState(() {
          nickname = result;
        });
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error refreshing nickname: $e');
      }
    }
  }

  // データ再取得メソッドを追加
  Future<void> _refreshCartData() async {
    try {
      // カートデータを取得(共通関数を使用)
      final Map<String, dynamic> fetchedCartData = await _fetchCartData();
      Map<String, dynamic>? cartInfo;
      List<CartDetail> cartDetails = <CartDetail>[];
      cartInfo = fetchedCartData['cartInfo'] != null
          ? Map<String, dynamic>.from(fetchedCartData['cartInfo'] as Map)
          : null;

      cartDetails = (fetchedCartData['cartDetails'] as List?)?.cast<CartDetail>() ?? <CartDetail>[];

      if (!mounted) {
        return;
      }

      setState(() {
        if (cartInfo == null || cartInfo.isEmpty) {
          // カートが空の場合
          cartData = null;
          cartDetailsData = null;
        } else {
          cartData = Cart.fromJson(cartInfo);
          cartDetailsData = cartDetails.isNotEmpty ? cartDetails : null;
        }
        _calculateTotals();
      });
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error refreshing cart data: $e');
      }
    }
  }

  // カート関連データを取得する共通関数
  Future<Map<String, dynamic>> _fetchCartData([String? userIdParam]) async {
    final userId = userIdParam ?? ref.read(supabaseClientProvider).auth.currentUser?.id;

    if (userId == null) {
      throw Exception('ユーザーが認証されていません');
    }

    final orderRepository = ref.read(orderRepositoryProvider);

    // カート情報を取得（店舗名はstoresテーブルから取得）
    final cartInfo = await orderRepository.getCartWithStore(userId);

    if (cartInfo == null) {
      // 空の場合の処理
      return {'cartInfo': null, 'cartDetails': <CartDetail>[]};
    }

    // カート情報が存在する場合、カート詳細情報を取得
    final cartDetails = await orderRepository.getCartDetails(userId);

    return {'cartInfo': cartInfo, 'cartDetails': cartDetails};
  }

  @override
  Widget build(BuildContext context) {
    final hasCartItems = (cartDetailsData?.length ?? 0) > 0;

    return _isLoading
        ? Center(child: CircularProgressIndicator(color: MyColors.circularProgressIndicatorColor))
        : ColoredBox(
            color: MyColors.backgroundGrey,
            child: CustomScrollView(
              slivers: <Widget>[
                ConversationalOrderEntrySection(
                  // カートが上限（10 点）に達していたら、チャット注文の導線も押せなくする
                  enabled:
                      (cartDetailsData?.fold<int>(0, (sum, item) => sum + item.count) ?? 0) <
                      maxOrderItemCount,
                ), // チャット注文への導線
                const SliverToBoxAdapter(child: SizedBox(height: 5)),
                SelectedStoreSection(cart: cartData), //利用店舗
                const SliverToBoxAdapter(child: SizedBox(height: 5)),
                SelectedPickupMethodSection(cart: cartData), //利用方法
                SelectedProductSection(
                  cart: cartData,
                  cartDetailsData: cartDetailsData,
                  onRefreshCart: _refreshCartData,
                ), //選択商品
                const CheckBoxPaperBag(), //paper bag
                if (hasCartItems) ...[
                  GrandTotalSection(
                    taxRate: cartData?.getTaxRateAsPercent() ?? 0,
                    totalAmountExcludingTax: CartDetail.calculateTotalSubtotalSafe(cartDetailsData),
                    totalTax: Cart.formatWithComma(_totalTax ?? 0),
                    totalAmountIncludingTax: Cart.formatWithComma(_totalAmountIncludingTax ?? 0),
                    itemCount: cartDetailsData?.length ?? 0,
                  ), // 合計金額表示エリア
                  CardInfoAndButtonSettlement(
                    cart: cartData,
                    cartDetailsData: cartDetailsData,
                    totalAmountExcludingTax: _totalAmountExcludingTax ?? 0,
                    totalAmountIncludingTax: _totalAmountIncludingTax ?? 0,
                    cardData: cardData,
                    onRefreshOrders: widget.onRefreshOrders,
                    nickname: nickname?.nickName,
                  ), //利用規約・決済実施
                ],
                const SliverToBoxAdapter(child: SizedBox(height: 10)),
                NickNameSection(
                  nickname: nickname,
                  onNicknameUpdated: _refreshNicknameData,
                ), // ニックネーム表示
                const SliverToBoxAdapter(child: SizedBox(height: 50)),
              ],
            ),
          );
  }
}

/// ニックネーム表示エリア
class NickNameSection extends ConsumerWidget {
  const NickNameSection({super.key, required this.nickname, this.onNicknameUpdated});

  final UserNickname? nickname;
  final VoidCallback? onNicknameUpdated;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SliverPadding(
      padding: const EdgeInsets.symmetric(horizontal: 15),
      sliver: SliverToBoxAdapter(
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (nickname != null)
              Row(
                children: [
                  MyCustomText(text: 'ニックネーム:', textColor: MyColors.greyText),
                  GestureDetector(
                    onTap: () => showNicknameActionSheet(
                      context,
                      onNicknameUpdated: onNicknameUpdated,
                      nicknameRepository: ref.read(nicknameRepositoryProvider),
                      supabaseClient: ref.read(supabaseClientProvider),
                    ),
                    child: MyCustomText(text: nickname!.nickName, textColor: MyColors.greenText),
                  ),
                ],
              )
            else
              GestureDetector(
                onTap: () => showNickNameModal(
                  context,
                  onNicknameUpdated: onNicknameUpdated,
                  nicknameRepository: ref.read(nicknameRepositoryProvider),
                  supabaseClient: ref.read(supabaseClientProvider),
                ),
                child: MyCustomText(text: 'ニックネームを使用する', textColor: MyColors.greenText),
              ),
          ],
        ),
      ),
    );
  }
}
