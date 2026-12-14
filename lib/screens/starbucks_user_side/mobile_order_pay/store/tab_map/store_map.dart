import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../../core/models/store_mobile_order.dart';
import '../../../../../provider/selected_tab_provider.dart';
import 'store_map_contents.dart';

// 親ウィジェットから可視性情報を受け取るように変更
class StoreSelectTabMapViewMap extends ConsumerStatefulWidget {
  // 親から渡される可視性情報
  const StoreSelectTabMapViewMap({
    super.key,
    this.isVisible = false,
    required this.onShowSelector,
    this.targetStoreTabMap,
  });
  final bool isVisible;
  final StoreMobileOrder? targetStoreTabMap;
  final VoidCallback onShowSelector;

  @override
  ConsumerState<StoreSelectTabMapViewMap> createState() => _StoreSelectTabMapViewMapState();
}

class _StoreSelectTabMapViewMapState extends ConsumerState<StoreSelectTabMapViewMap> {
  bool _isInitialized = false;

  @override
  void initState() {
    super.initState();
    // 可視性がtrueならすぐに初期化(オフラインとの兼ね合いの関係）
    if (widget.isVisible) {
      _isInitialized = true;
    }
  }

  @override
  void didUpdateWidget(StoreSelectTabMapViewMap oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 可視性が変更された場合
    if (widget.isVisible && !_isInitialized) {
      setState(() {
        _isInitialized = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) {
          return;
        }
        // アプリのHome画面に戻る
        ref.read(selectedTabProvider.notifier).setTab(0);
      },
      child: MapContentsView(
        onShowSelector: widget.onShowSelector,
        targetStoreTabMap: widget.targetStoreTabMap,
      ),
    );
  }
}
