import '../../../core/models/conversational_order.dart';

/// 発話の解釈に渡す文脈
///
/// モデルには発話・現在の下書き・絞った候補・直近の会話だけを渡し、
/// 認証情報や決済情報は含めない。
class OrderAssistantContext {
  const OrderAssistantContext({
    required this.draft,
    required this.productNames,
    required this.storeNames,
    this.history = const [],
    this.categoryNames = const [],
  });

  /// 会話履歴として渡す発言の最大件数（直近3往復）
  static const int maxHistoryMessages = 6;

  /// 会話履歴の1発言あたりの最大文字数
  static const int maxHistoryTextLength = 300;

  /// 商品カテゴリ名の最大件数
  static const int maxCategoryNames = 20;

  final OrderDraft draft;
  final List<String> productNames;
  final List<String> storeNames;

  /// 直近の会話（今回の発話は含まない。古い順）
  final List<ConversationMessage> history;

  /// 商品カテゴリ名（質問の照合に使う。例: コーヒー・ラテ・ティー）
  final List<String> categoryNames;

  /// チャットの発言から、モデルに渡す会話履歴を作る
  ///
  /// - 最初の挨拶（先頭のアシスタント発言）は除く
  /// - 直近 [maxHistoryMessages] 件だけを、古い順に残す
  /// - 直前のアシスタント発言には、画面に出ていた選択肢のラベルを「（選択肢：A／B）」として添える
  /// - 各発言は [maxHistoryTextLength] 文字で切る
  ///
  /// [messages] には今回の発話を含めない。
  static List<ConversationMessage> buildHistory(
    List<ConversationMessage> messages, {
    List<String> lastChoiceLabels = const [],
  }) {
    final hasGreeting = messages.isNotEmpty && messages.first.role == ConversationRole.assistant;
    final conversation = messages.skip(hasGreeting ? 1 : 0).toList();
    final recent = conversation.length > maxHistoryMessages
        ? conversation.sublist(conversation.length - maxHistoryMessages)
        : conversation;

    return [
      for (var i = 0; i < recent.length; i++)
        ConversationMessage(
          role: recent[i].role,
          text: _clip(
            i == recent.length - 1 &&
                    recent[i].role == ConversationRole.assistant &&
                    lastChoiceLabels.isNotEmpty
                ? '${recent[i].text}（選択肢：${lastChoiceLabels.join('／')}）'
                : recent[i].text,
          ),
        ),
    ];
  }

  // サロゲートペアを分断しないよう、文字（コードポイント）単位で切る
  static String _clip(String text) {
    final runes = text.runes;
    if (runes.length <= maxHistoryTextLength) {
      return text;
    }
    return String.fromCharCodes(runes.take(maxHistoryTextLength));
  }
}

/// 発話から意図と注文変更案を作る窓口
///
/// 段階1の初期実装はルールベースのスタブ（StubOrderAssistantGateway）。
/// サーバーで解釈する実装は RemoteOrderAssistantGateway（接続先は Supabase Edge Function）。
/// 実装は解釈結果を返すだけで、カート更新や注文確定は行わない。
/// 戻り値は将来 Stream（部分結果）に替えられるよう、呼び出し側は1つの結果だけを前提にしない。
abstract interface class OrderAssistantGateway {
  Future<OrderInterpretation> interpret({
    required String text,
    required OrderAssistantContext context,
  });
}
