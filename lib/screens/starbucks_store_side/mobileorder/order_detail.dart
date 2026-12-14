import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../constants/design_tokens.g.dart';
import '../../../constants/provided_status.dart';
import '../../../core/models/store_order.dart';
import '../../../core/services/logger_service.dart';
import '../../../provider/repository_providers.dart';
import '../../../shared/widgets/dialogs/app_dialog.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import 'widgets/order_status_badge.dart';

/// 店舗側の注文の詳細。状態に応じた操作（準備完了の通知・受取済）をここに集約する。
///
/// 更新に成功すると `true` を返して閉じる（一覧が再取得する）。
class StoreSideOrderDetail extends ConsumerStatefulWidget {
  const StoreSideOrderDetail({super.key, required this.order});

  final StoreOrder order;

  static String routeName = '/starbucks_store_side_order_detail';

  @override
  ConsumerState<StoreSideOrderDetail> createState() => _StoreSideOrderDetailState();
}

class _StoreSideOrderDetailState extends ConsumerState<StoreSideOrderDetail> {
  /// 更新の処理中。二重送信を防ぐため、ボタンを無効にする。
  bool _isUpdating = false;

  Future<void> _confirmAndUpdate({
    required String title,
    required String message,
    required ProvidedStatus to,
  }) async {
    final order = widget.order;
    final confirmed = await showAppConfirmDialog(context, title: title, message: message);
    if (confirmed != true || !mounted) {
      return;
    }

    // 非同期処理の前に取得しておく
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final repository = ref.read(storeOrderRepositoryProvider);

    setState(() => _isUpdating = true);
    try {
      await repository.updateProvidedStatus(order.orderId, from: order.providedStatus, to: to);
      if (!mounted) {
        return;
      }
      router.pop(true);
    } catch (error) {
      LoggerService.warn('店舗側の注文の状態の更新に失敗しました: orderID=${order.orderId}', error);
      messenger.showSnackBar(
        const SnackBar(content: Text('ステータスの更新に失敗しました。'), duration: Duration(seconds: 3)),
      );
      if (mounted) {
        setState(() => _isUpdating = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final order = widget.order;

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0, //背景色が灰色になるのを防ぐオプション
        backgroundColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new),
          tooltip: '戻る',
          onPressed: () => context.pop(),
        ),
        title: const MyCustomText(text: '注文の詳細', fontSize: 20),
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
          children: [
            const _DetailLabel(text: '受取番号'),
            MyCustomText(text: order.pickupNumber, fontSize: 30),
            const SizedBox(height: 15),
            const _DetailLabel(text: '注文時刻'),
            MyCustomText(text: DateFormat('yyyy/M/d HH:mm').format(order.createdAt), fontSize: 18),
            const SizedBox(height: 15),
            const _DetailLabel(text: '利用区分'),
            MyCustomText(text: order.usageLabel, fontSize: 18),
            const SizedBox(height: 15),
            const _DetailLabel(text: '状態'),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: OrderStatusBadge(status: order.providedStatus),
            ),
            const SizedBox(height: 20),
            const Divider(height: 1),
            const SizedBox(height: 10),
            const _DetailLabel(text: '商品'),
            for (final item in order.items) _OrderItemRow(item: item),
            const SizedBox(height: 20),
            _ActionButton(order: order, isUpdating: _isUpdating, onConfirm: _confirmAndUpdate),
          ],
        ),
      ),
    );
  }
}

class _DetailLabel extends StatelessWidget {
  const _DetailLabel({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return MyCustomText(
      text: text,
      fontSize: 14,
      fontWeight: FontWeight.bold,
      textColor: DesignTokens.colorSemanticTextSecondary,
    );
  }
}

class _OrderItemRow extends StatelessWidget {
  const _OrderItemRow({required this.item});
  final StoreOrderItem item;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MyCustomText(
                  text: item.productName,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  softwrap: true,
                ),
                MyCustomText(
                  text: '${item.temperatureType} / ${item.sizeName}',
                  fontSize: 14,
                  textColor: DesignTokens.colorSemanticTextSecondary,
                  softwrap: true,
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          MyCustomText(text: '× ${item.count}', fontSize: 16),
        ],
      ),
    );
  }
}

/// 状態に応じた操作ボタン。操作できない状態（受取済など）では何も出さない。
class _ActionButton extends StatelessWidget {
  const _ActionButton({required this.order, required this.isUpdating, required this.onConfirm});

  final StoreOrder order;
  final bool isUpdating;
  final Future<void> Function({
    required String title,
    required String message,
    required ProvidedStatus to,
  })
  onConfirm;

  @override
  Widget build(BuildContext context) {
    final String label;
    final VoidCallback action;
    switch (order.providedStatus) {
      case ProvidedStatus.pending:
        label = '準備完了を通知';
        action = () => onConfirm(
          title: '準備完了を通知しますか？',
          message: 'お客様に通知が届きます。取り消せません。',
          to: ProvidedStatus.preparing,
        );
      case ProvidedStatus.preparing:
        label = '受取済にする';
        action = () =>
            onConfirm(title: '受取済にしますか？', message: 'お客様に商品を渡しましたか？', to: ProvidedStatus.provided);
      case ProvidedStatus.provided:
      case ProvidedStatus.cancelled:
        return const SizedBox.shrink();
    }

    return FilledButton(
      onPressed: isUpdating ? null : action,
      style: FilledButton.styleFrom(
        backgroundColor: DesignTokens.colorSemanticActionPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 20),
        minimumSize: const Size(0, 50),
      ),
      child: MyCustomText(
        text: label,
        fontSize: 16,
        fontWeight: FontWeight.w500,
        textColor: DesignTokens.colorSemanticActionOnPrimary,
      ),
    );
  }
}
