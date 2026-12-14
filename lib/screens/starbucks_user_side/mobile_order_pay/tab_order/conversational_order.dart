import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../../../../constants/design_tokens.g.dart';
import '../../../../constants/my_colors.dart';
import '../../../../constants/order_limits.dart';
import '../../../../constants/order_type.dart';
import '../../../../core/models/conversational_order.dart';
import '../../../../core/models/store_mobile_order.dart';
import '../../../../provider/conversational_order_provider.dart';
import '../../../../provider/location_state_provider.dart';
import '../../../../provider/responsive_dimensions_provider.dart';
import '../../../../provider/speech_input_provider.dart';
import '../../../../services/mobile_order_pay/conversational_order/order_draft_resolver.dart';
import '../../../../services/mobile_order_pay/conversational_order/order_entry_planner.dart';
import '../../../../services/mobile_order_pay/conversational_order/speech_input.dart';
import '../../../../shared/widgets/dialogs/app_dialog.dart';
import '../../../../shared/widgets/dialogs/error_dialog.dart';
import '../../../../shared/widgets/dialogs/offline_dialog.dart';
import '../../../../shared/widgets/headers/fixed_header.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';
import '../mobileorder_tab_container.dart';
import '../store/tab_map/store_map_contents.dart' show markerIconCache;

// 処理中の吹き出しに出す文言。発話の解釈中と、カート反映中で出し分ける
const List<String> _composingPhrases = ['オーダーを構成中', 'ご希望を確認中', 'メニューを探しています', 'カスタムを確認中'];
const List<String> _applyingPhrases = ['カートに反映中', 'ご注文内容を確認中'];

// 既存カートがある場合の反映方法
enum _CartMergeChoice { add, replace }

/// チャットで注文内容を組み立て、既存の注文確認画面（tab_order/order.dart）へ反映する画面
///
/// Issue #998 段階1。発話の解釈は現状ルールベースのスタブで、模擬注文として扱う。
class MobileOrderConversationalOrder extends ConsumerStatefulWidget {
  const MobileOrderConversationalOrder({super.key});
  static String routeName = '/mobile_order_conversation';

  @override
  ConsumerState<MobileOrderConversationalOrder> createState() =>
      _MobileOrderConversationalOrderState();
}

class _MobileOrderConversationalOrderState extends ConsumerState<MobileOrderConversationalOrder>
    with WidgetsBindingObserver {
  // 入力欄の最大文字数（音声の認識結果を流すときも超えないようにする）
  static const int _maxInputLength = 200;

  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // アプリが裏に回ったら、聞き取り中の音声入力を打ち切る（マイクを開いたまま残さない）
  //
  // 権限の確認ダイアログでも状態が変わるため、聞き取り中（権限確認の後）だけが対象。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.paused) {
      return;
    }
    final speech = ref.read(speechInputNotifierProvider);
    if (speech.status == SpeechInputStatus.listening) {
      ref.read(speechInputNotifierProvider.notifier).cancel();
    }
  }

  // オフライン（機内モード・Wi-Fi オフなど）か。接続の種類が1つも無ければオフラインとみなす
  Future<bool> _isOffline() async {
    final results = await Connectivity().checkConnectivity();
    return results.isEmpty || results.every((r) => r == ConnectivityResult.none);
  }

  Future<void> _send(String text) async {
    // 選択肢のタップなどで送るときは、聞き取り中の音声入力を捨てる（認識結果が後から入力欄に入らないように）
    final speech = ref.read(speechInputNotifierProvider.notifier);
    if (ref.read(speechInputNotifierProvider).isBusy) {
      speech.cancel();
    }
    // オフラインなら発話を送らず、入力欄の内容も残す（接続が戻ったらそのまま送れる）
    if (await _isOffline()) {
      if (mounted) {
        showOfflineDialog(context);
      }
      return;
    }
    _textController.clear();
    final succeeded = await ref.read(conversationalOrderProvider.notifier).send(text);
    _scrollToBottom();
    // 処理中に接続が切れて失敗した場合も、共通の通信エラーダイアログで知らせる
    if (!succeeded && mounted && await _isOffline() && mounted) {
      showOfflineDialog(context);
    }
  }

  // 選択肢のタップ。変更案を直接適用するため、入力欄は触らない
  Future<void> _selectQuickReply(QuickReply reply) async {
    if (reply.opensStorePicker) {
      await _pickStore();
      return;
    }
    if (reply.opensProductPicker) {
      await _pickProduct();
      return;
    }
    final succeeded = await ref.read(conversationalOrderProvider.notifier).selectQuickReply(reply);
    await _afterSelection(succeeded);
  }

  // 店舗の一覧（ボトムシート）から選ぶ。画面遷移しないため、チャットの下書きは保持される
  Future<void> _pickStore() async {
    final notifier = ref.read(conversationalOrderProvider.notifier);
    final selected = await showModalBottomSheet<StoreMobileOrder>(
      context: context,
      isScrollControlled: true,
      enableDrag: false, // 地図を動かす操作でシートが閉じないようにする
      builder: (_) => _StorePickerSheet(
        stores: notifier.pickableStores(),
        position: ref.read(locationProvider).position,
      ),
    );
    if (selected == null || !mounted) {
      return;
    }
    await _afterSelection(await notifier.selectStore(selected));
  }

  // 商品の一覧（ボトムシート）から選ぶ。店舗の一覧と同じく、チャットの下書きは保持される
  Future<void> _pickProduct() async {
    final notifier = ref.read(conversationalOrderProvider.notifier);
    final products = await notifier.pickableProducts();
    if (!mounted) {
      return;
    }
    if (products == null) {
      await _afterSelection(false);
      return;
    }
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => FractionallySizedBox(
        heightFactor: 0.7,
        child: _PickerList<String>(
          items: products,
          titleOf: (name) => name,
          hintText: '商品名で絞り込む',
          emptyText: '該当する商品がありません',
        ),
      ),
    );
    if (selected == null || !mounted) {
      return;
    }
    await _afterSelection(await notifier.selectProduct(selected));
  }

  // 選択後の共通処理。失敗が接続切れによるものなら、共通の通信エラーダイアログで知らせる
  Future<void> _afterSelection(bool succeeded) async {
    _scrollToBottom();
    if (!succeeded && mounted && await _isOffline() && mounted) {
      showOfflineDialog(context);
    }
  }

  // 認識結果を入力欄へ流す。送信はしない（利用者が編集・確認してから送る）
  //
  // 入力済みの文字がある場合は、その後ろに続ける。
  void _applyRecognized(String text) {
    final merged = (_textController.text + text).characters.take(_maxInputLength).string;
    _textController.value = TextEditingValue(
      text: merged,
      selection: TextSelection.collapsed(offset: merged.length),
    );
  }

  // 音声入力に失敗したとき。チャットの入力欄はそのまま使える
  Future<void> _showSpeechFailure(SpeechInputFailure failure) async {
    if (failure == SpeechInputFailure.permissionDenied) {
      final openSettings = await showAppConfirmDialog(
        context,
        title: 'マイクの使用が許可されていません',
        message: '音声で入力するには、設定でマイクと音声認識を許可してください。文字での入力はそのまま使えます。',
        confirmLabel: '設定を開く',
      );
      if (openSettings ?? false) {
        await Geolocator.openAppSettings();
      }
      return;
    }
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(failure.message)));
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(_scrollController.position.maxScrollExtent);
      }
    });
  }

  // 下書きをカートへ反映し、注文確認画面へ戻る
  Future<void> _applyToCart() async {
    final notifier = ref.read(conversationalOrderProvider.notifier);
    final int cartItemCount;
    try {
      cartItemCount = await notifier.cartItemCount();
    } catch (_) {
      if (mounted) {
        showErrorDialog(context, 'カート情報の取得に失敗しました');
      }
      return;
    }
    if (!mounted) {
      return;
    }

    var replaceExisting = false;
    final addedCount = ref.read(conversationalOrderProvider).draft.quantity;
    if (cartItemCount > 0 &&
        !canAddSelectedCountToCart(cartItemCount: cartItemCount, selectedCount: addedCount)) {
      // 追加すると 1 回の注文の上限を超える。置き換えるか、やめるかだけを選べる
      final replace = await showAppConfirmDialog(
        context,
        title: 'カートの点数が上限を超えます',
        message:
            'カートは今$cartItemCount点で、$addedCount点を追加すると、'
            '1回の注文の上限（$maxOrderItemCount点）を超えます。カートを空にして置き換えますか？',
        confirmLabel: '置き換える',
      );
      if (!(replace ?? false)) {
        return;
      }
      replaceExisting = true;
    } else if (cartItemCount > 0) {
      // 既存カートの商品を黙って上書きしない
      final choice = await showAppChoiceDialog<_CartMergeChoice>(
        context,
        title: 'カートに商品があります',
        message: 'カートの商品に追加するか、カートを空にして置き換えるかを選んでください。',
        primaryLabel: '追加する',
        primaryValue: _CartMergeChoice.add,
        secondaryLabel: '置き換える',
        secondaryValue: _CartMergeChoice.replace,
      );
      if (choice == null) {
        return;
      }
      replaceExisting = choice == _CartMergeChoice.replace;
    }

    final succeeded = await notifier.applyToCart(replaceExisting: replaceExisting);
    if (!mounted) {
      return;
    }
    if (!succeeded) {
      showErrorDialog(context, '注文内容のカート反映に失敗しました');
      return;
    }
    // 注文確認画面（モバイルオーダートップ）へ戻る
    context.go(MobileOrderTabContainer.routeName);
  }

  @override
  Widget build(BuildContext context) {
    final orderState = ref.watch(conversationalOrderProvider);
    final bubbleMaxWidth = ref.watch(responsiveDimensionsProvider).width * 0.75;

    final speechState = ref.watch(speechInputNotifierProvider);
    final speechNotifier = ref.read(speechInputNotifierProvider.notifier);

    // 返信が増えたら最下部へ
    ref.listen(conversationalOrderProvider.select((s) => s.messages.length), (_, _) {
      _scrollToBottom();
    });
    // 「考え中」の吹き出しが出たときも最下部へ（見えない位置に出ないように）
    ref.listen(conversationalOrderProvider.select((s) => s.isProcessing), (_, processing) {
      if (processing) {
        _scrollToBottom();
      }
    });
    // 音声の認識結果は、新しい結果が届いたときに1回だけ入力欄へ流す
    ref.listen(speechInputNotifierProvider.select((s) => s.result), (_, result) {
      if (result != null) {
        _applyRecognized(result.text);
      }
    });
    ref.listen(speechInputNotifierProvider.select((s) => s.failure), (_, failure) {
      if (failure != null) {
        _showSpeechFailure(failure);
      }
    });

    return FixedHeaderCommonComponent(
      isLeadingIcon: true,
      icon: const Icon(Icons.close),
      onIconPressed: () => context.go(MobileOrderTabContainer.routeName),
      headerText: 'チャットで注文',
      appBarBackgroundColor: MyColors.backgroundGrey,
      bodyBackgroundColor: MyColors.backgroundGrey,
      isFab: false,
      actions: [
        TextButton(
          onPressed: () => ref.read(conversationalOrderProvider.notifier).reset(),
          child: const MyCustomText(text: 'やり直す', textColor: MyColors.greenText),
        ),
      ],
      body: ColoredBox(
        color: MyColors.backgroundGrey,
        child: Column(
          children: [
            const _MockOrderNotice(),
            // 選択肢・注文内容・反映ボタンは、メッセージの末尾に置いて一緒にスクロールさせる。
            // 画面に固定すると、キーボードを開いたときに高さが足りずオーバーフローする
            // （固定するのは、注意書き・進行バー・入力欄だけ）
            Expanded(
              // 件数は多くないため、最下部への移動（maxScrollExtent）が正確になる ListView を使う
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsets.all(12),
                children: [
                  for (final message in orderState.messages)
                    _MessageBubble(message: message, maxWidth: bubbleMaxWidth),
                  // 処理中は、返信の続きとして「考え中」の吹き出しを出す
                  if (orderState.isProcessing)
                    _ThinkingBubble(
                      phrases: orderState.isApplyingToCart ? _applyingPhrases : _composingPhrases,
                    ),
                  _ConversationFooter(
                    state: orderState,
                    onChoice: _send,
                    onQuickReply: _selectQuickReply,
                    onApply: _applyToCart,
                  ),
                ],
              ),
            ),
            _InputBar(
              controller: _textController,
              maxLength: _maxInputLength,
              onSubmitted: orderState.isProcessing ? null : _send,
              speech: speechState,
              onMicPressed: speechNotifier.startListening,
              onStopPressed: speechNotifier.stopListening,
              onCancelPressed: speechNotifier.cancel,
            ),
          ],
        ),
      ),
    );
  }
}

// メッセージの末尾に並べる、選択肢・現在の注文内容・反映ボタン
class _ConversationFooter extends StatelessWidget {
  const _ConversationFooter({
    required this.state,
    required this.onChoice,
    required this.onQuickReply,
    required this.onApply,
  });
  final ConversationalOrderState state;
  final ValueChanged<String> onChoice;
  final ValueChanged<QuickReply> onQuickReply;
  final VoidCallback onApply;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        if (state.choices.isNotEmpty || state.quickReplies.isNotEmpty)
          _ChoiceChips(
            items: [
              for (final choice in state.choices)
                _ChipItem(label: choice, onTap: () => onChoice(choice)),
              for (final reply in state.quickReplies)
                _ChipItem(label: reply.label, onTap: () => onQuickReply(reply)),
            ],
            enabled: !state.isProcessing,
          ),
        _DraftSummary(draft: state.draft),
        if (state.draft.isReady) _ApplyButton(onPressed: state.isProcessing ? null : onApply),
      ],
    );
  }
}

// 模擬注文であることの表示
class _MockOrderNotice extends StatelessWidget {
  const _MockOrderNotice();

  @override
  Widget build(BuildContext context) {
    return const SizedBox(
      width: double.infinity,
      child: ColoredBox(
        color: Color(0xFFFFF4E0),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MyCustomText(
                text: '模擬注文：試験中の機能です。実際の店舗への発注・課金は行われません。',
                fontSize: 12,
                textColor: Colors.black87,
              ),
              SizedBox(height: 2),
              MyCustomText(
                text: '入力した内容は、解釈のため外部の AI サービス（Anthropic）へ送られます。',
                fontSize: 12,
                textColor: Colors.black87,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// チャットの吹き出し
class _MessageBubble extends StatelessWidget {
  const _MessageBubble({required this.message, required this.maxWidth});
  final ConversationMessage message;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == ConversationRole.user;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        constraints: BoxConstraints(maxWidth: maxWidth),
        decoration: BoxDecoration(
          color: isUser ? MyColors.greenButton : Colors.white,
          borderRadius: BorderRadius.circular(12),
        ),
        child: MyCustomText(
          text: message.text,
          fontSize: 14,
          textColor: isUser ? Colors.white : Colors.black,
          // MyCustomText は既定で折り返さないため、長い文が吹き出しから切れる
          softwrap: true,
        ),
      ),
    );
  }
}

// AI の処理中に出す吹き出し。文言を一定間隔で入れ替え、末尾の点を順に点滅させる
//
// Timer ではなく AnimationController で時間を進める（テストで未完了の Timer が残らない）。
class _ThinkingBubble extends StatefulWidget {
  const _ThinkingBubble({required this.phrases});

  // 順に入れ替えて表示する文言
  final List<String> phrases;

  @override
  State<_ThinkingBubble> createState() => _ThinkingBubbleState();
}

class _ThinkingBubbleState extends State<_ThinkingBubble> with SingleTickerProviderStateMixin {
  static const Duration _phraseDuration = Duration(milliseconds: 2400);
  static const int _dotCount = 3;

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _phraseDuration * widget.phrases.length,
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Semantics(
        liveRegion: true,
        label: 'AI が注文内容を処理しています',
        excludeSemantics: true,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) {
              final elapsedMs = (_controller.value * _controller.duration!.inMilliseconds).floor();
              final phraseIndex = elapsedMs ~/ _phraseDuration.inMilliseconds;
              final activeDot = (elapsedMs ~/ 400) % _dotCount;
              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 300),
                    child: MyCustomText(
                      key: ValueKey(phraseIndex),
                      text: widget.phrases[phraseIndex % widget.phrases.length],
                      fontSize: 14,
                      textColor: DesignTokens.colorSemanticTextSecondary,
                    ),
                  ),
                  const SizedBox(width: 4),
                  for (var i = 0; i < _dotCount; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 1.5),
                      child: Opacity(
                        opacity: i == activeDot ? 1 : 0.3,
                        child: const SizedBox.square(
                          dimension: 5,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: DesignTokens.colorSemanticActionPrimary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

// 選択肢1つ分の表示文言とタップ時の処理
class _ChipItem {
  const _ChipItem({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;
}

// 返信に添える選択肢（曖昧な指定の選び直しと、次の質問への答え）
class _ChoiceChips extends StatelessWidget {
  const _ChoiceChips({required this.items, required this.enabled});
  final List<_ChipItem> items;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final item in items)
            ActionChip(label: Text(item.label), onPressed: enabled ? item.onTap : null),
        ],
      ),
    );
  }
}

// 一覧から選ぶ部分（名前で絞り込める。店舗・商品で共用）
class _PickerList<T> extends StatefulWidget {
  const _PickerList({
    required this.items,
    required this.titleOf,
    required this.hintText,
    required this.emptyText,
    this.subtitleOf,
  });
  final List<T> items;
  final String Function(T item) titleOf;
  final String? Function(T item)? subtitleOf;
  final String hintText;
  final String emptyText;

  @override
  State<_PickerList<T>> createState() => _PickerListState<T>();
}

class _PickerListState<T> extends State<_PickerList<T>> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final query = _query.trim();
    final visible = widget.items.where((item) => widget.titleOf(item).contains(query)).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: TextField(
            onChanged: (value) => setState(() => _query = value),
            decoration: InputDecoration(
              hintText: widget.hintText,
              prefixIcon: const Icon(Icons.search),
              isDense: true,
            ),
          ),
        ),
        Expanded(
          child: visible.isEmpty
              ? Center(child: MyCustomText(text: widget.emptyText))
              : ListView.builder(
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final item = visible[index];
                    final subtitle = widget.subtitleOf?.call(item);
                    return ListTile(
                      title: MyCustomText(text: widget.titleOf(item), fontSize: 15, softwrap: true),
                      subtitle: subtitle == null
                          ? null
                          : MyCustomText(
                              text: subtitle,
                              fontSize: 12,
                              textColor: DesignTokens.colorSemanticTextSecondary,
                              softwrap: true,
                            ),
                      onTap: () => Navigator.of(context).pop(item),
                    );
                  },
                ),
        ),
      ],
    );
  }
}

// 店舗を選ぶボトムシート。リスト（近い順・距離と住所つき）と地図（現在地と店舗の位置）を切り替えられる
class _StorePickerSheet extends StatefulWidget {
  const _StorePickerSheet({required this.stores, required this.position});
  final List<StoreMobileOrder> stores;

  /// 現在地（分からない場合は null）
  final Position? position;

  @override
  State<_StorePickerSheet> createState() => _StorePickerSheetState();
}

class _StorePickerSheetState extends State<_StorePickerSheet> {
  bool _showMap = false;

  // 距離は「現在地から約350m」の形で、住所と並べて見せる
  String? _subtitle(StoreMobileOrder store) {
    final distance = OrderEntryPlanner.formatDistance(store.distance);
    final parts = [?(distance == null ? null : '現在地から$distance'), ?store.address];
    return parts.isEmpty ? null : parts.join('　');
  }

  @override
  Widget build(BuildContext context) {
    return FractionallySizedBox(
      heightFactor: 0.8,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('リスト'), icon: Icon(Icons.list)),
                ButtonSegment(value: true, label: Text('地図'), icon: Icon(Icons.map_outlined)),
              ],
              selected: {_showMap},
              showSelectedIcon: false,
              onSelectionChanged: (selection) => setState(() => _showMap = selection.first),
            ),
          ),
          Expanded(
            child: _showMap
                ? _StoreMap(stores: widget.stores, position: widget.position, subtitleOf: _subtitle)
                : _PickerList<StoreMobileOrder>(
                    items: widget.stores,
                    titleOf: (store) => store.storeName,
                    subtitleOf: _subtitle,
                    hintText: '店舗名で絞り込む',
                    emptyText: '該当する店舗がありません',
                  ),
          ),
        ],
      ),
    );
  }
}

// 現在地と店舗の位置を表示する地図。店舗のピンをタップすると、下に詳細と「この店舗にする」が出る
class _StoreMap extends StatefulWidget {
  const _StoreMap({required this.stores, required this.position, required this.subtitleOf});
  final List<StoreMobileOrder> stores;
  final Position? position;
  final String? Function(StoreMobileOrder store) subtitleOf;

  @override
  State<_StoreMap> createState() => _StoreMapState();
}

class _StoreMapState extends State<_StoreMap> {
  // 現在地も店舗の座標も分からないときの表示位置（東京駅）
  static const LatLng _fallbackTarget = LatLng(35.681236, 139.767125);

  StoreMobileOrder? _focused;

  @override
  void initState() {
    super.initState();
    // 店舗の地図と同じピン画像を使う（読み込み前は既定のピンで描き、読み込めたら描き直す）
    markerIconCache.preloadIcons().then((_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  // 最寄りの店舗が遠いときは、見える範囲を広げる
  static double _zoomFor(double? nearestKm) {
    if (nearestKm == null) {
      return 14;
    }
    if (nearestKm <= 1) {
      return 15;
    }
    if (nearestKm <= 3) {
      return 14;
    }
    if (nearestKm <= 10) {
      return 12;
    }
    return nearestKm <= 50 ? 10 : 8;
  }

  @override
  Widget build(BuildContext context) {
    final located = widget.stores.where((s) => s.latitude != null && s.longitude != null).toList();
    final position = widget.position;
    final first = located.isEmpty ? null : located.first;
    final target = position != null
        ? LatLng(position.latitude, position.longitude)
        : (first == null ? _fallbackTarget : LatLng(first.latitude!, first.longitude!));
    // 店舗は近い順に渡されるため、距離が分かれば先頭が最寄り
    final nearestKm = position == null ? null : first?.distance;
    final focused = _focused;

    return Stack(
      children: [
        GoogleMap(
          initialCameraPosition: CameraPosition(target: target, zoom: _zoomFor(nearestKm)),
          myLocationEnabled: position != null,
          myLocationButtonEnabled: position != null,
          zoomControlsEnabled: false,
          mapToolbarEnabled: false,
          markers: {
            for (final store in located)
              Marker(
                markerId: MarkerId(store.storeNumber),
                position: LatLng(store.latitude!, store.longitude!),
                icon: markerIconCache.getIconForStore(true), // 一覧には今注文できる店舗だけが出る
                onTap: () => setState(() => _focused = store),
              ),
          },
          onTap: (_) => setState(() => _focused = null),
        ),
        if (focused != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: .start,
                  children: [
                    MyCustomText(
                      text: focused.storeName,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      softwrap: true,
                    ),
                    if (widget.subtitleOf(focused) case final subtitle?)
                      MyCustomText(text: subtitle, fontSize: 12, softwrap: true),
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: DesignTokens.colorSemanticActionPrimary,
                        ),
                        onPressed: () => Navigator.of(context).pop(focused),
                        child: const Text('この店舗にする'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

// 現在の注文内容（カタログ照合済みの値のみ表示する）
class _DraftSummary extends StatelessWidget {
  const _DraftSummary({required this.draft});
  final OrderDraft draft;

  // 商品が決まる前に受けた指定に添える注記
  static const String _pendingSuffix = '（受付済み・商品確定後に反映）';

  @override
  Widget build(BuildContext context) {
    const unset = '未指定';
    // 温度は商品名に添えて「カフェラテ（アイス）」の形で見せる（温度が未定なら商品名だけ）
    final productName = draft.productName;
    final temperatureName = draft.temperatureName;
    final product = productName == null
        ? unset
        : (temperatureName == null ? productName : '$productName（$temperatureName）');
    // 商品が決まる前に受けた指定は、確定値とは別に「受付済み」として見せる
    final pendingTemperature = draft.pendingTemperature?.label;
    final pendingSize = OrderDraftResolver.pendingSizeLabel(draft.pendingSize);
    final rows = <(String, String)>[
      ('商品', product),
      if (pendingTemperature != null) ('温度', '$pendingTemperature$_pendingSuffix'),
      ('サイズ', draft.sizeName ?? (pendingSize == null ? unset : '$pendingSize$_pendingSuffix')),
      ('数量', '${draft.quantity}'),
      ('店舗', draft.storeName ?? unset),
      ('利用方法', draft.usage?.label ?? unset),
    ];

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: MyColors.settingDivider),
      ),
      child: Column(
        crossAxisAlignment: .start,
        children: [
          const MyCustomText(text: '注文内容', fontSize: 14, fontWeight: FontWeight.bold),
          const SizedBox(height: 4),
          Wrap(
            spacing: 12,
            runSpacing: 2,
            children: [
              for (final (label, value) in rows)
                MyCustomText(
                  text: '$label：$value',
                  fontSize: 12,
                  textColor: value == unset ? MyColors.greyText : Colors.black,
                  softwrap: true,
                ),
            ],
          ),
        ],
      ),
    );
  }
}

// 注文確認画面へ反映するボタン
class _ApplyButton extends StatelessWidget {
  const _ApplyButton({required this.onPressed});
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton(
          onPressed: onPressed,
          style: ElevatedButton.styleFrom(
            backgroundColor: MyColors.fabGreenButton,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(32)),
          ),
          child: const MyCustomText(text: 'この内容で注文確認へ進む', textColor: Colors.white, fontSize: 16),
        ),
      ),
    );
  }
}

// 音声入力の失敗を知らせる文言
extension _SpeechFailureMessage on SpeechInputFailure {
  String get message {
    return switch (this) {
      SpeechInputFailure.noSpeech => '音声を聞き取れませんでした。もう一度話すか、文字で入力してください。',
      SpeechInputFailure.network => '通信できず音声を認識できませんでした。接続を確認するか、文字で入力してください。',
      SpeechInputFailure.interrupted => '音声入力が中断されました。もう一度お試しいただくか、文字で入力してください。',
      SpeechInputFailure.timeout => '音声の認識に時間がかかっています。もう一度お試しいただくか、文字で入力してください。',
      SpeechInputFailure.unavailable => 'この端末では音声入力を使えません。文字で入力してください。',
      SpeechInputFailure.permissionDenied ||
      SpeechInputFailure.unknown => '音声入力に失敗しました。文字で入力してください。',
    };
  }
}

// 発話の入力欄（文字の入力と、マイクボタンによる音声の入力）
//
// 音声は聞き取り中だけ入力欄を聞き取り表示に切り替える。認識結果は入力欄に入るだけで、送信は利用者が行う。
class _InputBar extends StatelessWidget {
  const _InputBar({
    required this.controller,
    required this.maxLength,
    required this.onSubmitted,
    required this.speech,
    required this.onMicPressed,
    required this.onStopPressed,
    required this.onCancelPressed,
  });
  final TextEditingController controller;
  final int maxLength;
  final ValueChanged<String>? onSubmitted;
  final SpeechInputState speech;
  final VoidCallback onMicPressed;
  final VoidCallback onStopPressed;
  final VoidCallback onCancelPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 4, 8),
      child: speech.isBusy
          ? _ListeningBar(
              speech: speech,
              onStopPressed: onStopPressed,
              onCancelPressed: onCancelPressed,
            )
          : Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: controller,
                    enabled: onSubmitted != null,
                    maxLength: maxLength,
                    textInputAction: TextInputAction.send,
                    onSubmitted: onSubmitted,
                    // 既定のテーマ色（紫）ではなく、アプリのグリーンで枠線・カーソルを描く
                    cursorColor: MyColors.greenButton,
                    decoration: const InputDecoration(
                      hintText: '商品名や店舗名などを入力',
                      hintStyle: TextStyle(color: DesignTokens.colorSemanticTextDisabled),
                      counterText: '',
                      filled: true,
                      fillColor: Colors.white,
                      isDense: true,
                      border: OutlineInputBorder(),
                      enabledBorder: OutlineInputBorder(
                        borderSide: BorderSide(color: MyColors.textFieldborderSide),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderSide: BorderSide(color: MyColors.greenButton, width: 2),
                      ),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.mic),
                  color: MyColors.greenText,
                  tooltip: '音声で入力',
                  onPressed: onSubmitted == null ? null : onMicPressed,
                ),
                IconButton(
                  icon: const Icon(Icons.send, color: MyColors.greenText),
                  onPressed: onSubmitted == null ? null : () => onSubmitted!(controller.text),
                ),
              ],
            ),
    );
  }
}

// 音声の聞き取り中の表示。途中の認識文字列を見せ、取消・停止（話し終えた）を選べる
class _ListeningBar extends StatelessWidget {
  const _ListeningBar({
    required this.speech,
    required this.onStopPressed,
    required this.onCancelPressed,
  });
  final SpeechInputState speech;
  final VoidCallback onStopPressed;
  final VoidCallback onCancelPressed;

  @override
  Widget build(BuildContext context) {
    final isListening = speech.status == SpeechInputStatus.listening;
    final label = speech.partialText.isNotEmpty
        ? speech.partialText
        : (isListening ? '話してください…' : '認識しています…');

    return Row(
      children: [
        IconButton(icon: const Icon(Icons.close), tooltip: '音声入力をやめる', onPressed: onCancelPressed),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: MyColors.greenButton, width: 2),
            ),
            child: Row(
              children: [
                Icon(
                  isListening ? Icons.mic : Icons.hourglass_top,
                  color: MyColors.greenText,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: MyCustomText(
                    text: label,
                    fontSize: 14,
                    textColor: speech.partialText.isEmpty ? MyColors.greyText : Colors.black,
                    softwrap: true,
                  ),
                ),
              ],
            ),
          ),
        ),
        // 聞き取り中だけ「話し終えた」を押せる（認識中は結果待ち）
        IconButton(
          icon: const Icon(Icons.stop_circle_outlined, color: MyColors.greenText),
          tooltip: '話し終えた',
          onPressed: isListening ? onStopPressed : null,
        ),
      ],
    );
  }
}
