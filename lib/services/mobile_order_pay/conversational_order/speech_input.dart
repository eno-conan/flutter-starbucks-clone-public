/// 音声入力の利用可否
enum SpeechInputAvailability {
  /// 認識を始められる
  available,

  /// マイクまたは音声認識の権限が許可されていない
  permissionDenied,

  /// 端末が音声認識に対応していない、または認識サービスを使えない
  unavailable,
}

/// 音声入力が結果を返せなかった理由
enum SpeechInputFailure {
  /// マイクまたは音声認識の権限が許可されていない
  permissionDenied,

  /// 端末が音声認識に対応していない、または認識サービスを使えない
  unavailable,

  /// 話し声が検出されなかった（無音・騒音のみ）
  noSpeech,

  /// 通信できず認識サービスに届かなかった
  network,

  /// 電話の着信やアプリの切り替えなどで、認識が途中で打ち切られた
  interrupted,

  /// 停止後、確定した認識結果が時間内に届かなかった
  timeout,

  /// 上記以外
  unknown,
}

/// 音声認識の途中経過と結果
sealed class SpeechInputEvent {
  const SpeechInputEvent();
}

/// 認識中の途中の文字列
///
/// 表示用であり、確定した発話として扱わない。
final class SpeechPartialResult extends SpeechInputEvent {
  const SpeechPartialResult(this.text);
  final String text;
}

/// 確定した認識結果
final class SpeechFinalResult extends SpeechInputEvent {
  const SpeechFinalResult(this.text);
  final String text;
}

/// 認識の失敗
final class SpeechInputFailed extends SpeechInputEvent {
  const SpeechInputFailed(this.failure);
  final SpeechInputFailure failure;
}

/// 音声を確定テキストに変換する入力アダプター
///
/// 特定のプラグインや認識サービスに依存しない。実装は端末の音声認識でもクラウドの認識でもよい。
/// 生の音声は保存しない。確定した文字列だけを返す。
abstract interface class SpeechInput {
  /// 利用できるかを確認する（必要なら権限を求める）
  Future<SpeechInputAvailability> initialize();

  /// 認識を始め、途中経過と結果を流す
  ///
  /// 最後の [SpeechFinalResult] または [SpeechInputFailed] を流したあとで閉じる。
  /// [localeId] は認識する言語（例: `ja-JP`）。
  Stream<SpeechInputEvent> listen({required String localeId});

  /// 録音をやめ、それまでの発話の確定結果を流させる
  Future<void> stop();

  /// 認識を打ち切り、結果を捨てる
  Future<void> cancel();
}

/// 音声認識を提供しない既定の実装（常に利用不可）
///
/// 実際の音声認識を `speechInputProvider` に差し込むまでの既定値。
class UnsupportedSpeechInput implements SpeechInput {
  const UnsupportedSpeechInput();

  @override
  Future<SpeechInputAvailability> initialize() async => SpeechInputAvailability.unavailable;

  @override
  Stream<SpeechInputEvent> listen({required String localeId}) => const Stream.empty();

  @override
  Future<void> stop() async {}

  @override
  Future<void> cancel() async {}
}
