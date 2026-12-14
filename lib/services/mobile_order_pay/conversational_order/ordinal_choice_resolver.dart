import 'stub_order_assistant_gateway.dart';

/// 「二つ目で」「最後の」など、直前に出した選択肢を順番で選ぶ発話を、モデルを使わずに解決する
///
/// 発話が「序数の表現＋付随語（の・で・をお願いします など）」だけのときに限って解決する。
/// 「二つ目のサイズを大きく」のように序数以外の内容が混じる発話は null を返し、モデルに任せる。
/// 「真ん中」は対応しない。画面状態や Riverpod には依存しない純粋関数。
class OrdinalChoiceResolver {
  const OrdinalChoiceResolver._();

  // 正規化のときに取り除く文字（空白と、読点・句点・感嘆符）
  static final RegExp _ignored = RegExp(r'[\s、。！!]');

  // 序数の後ろに付けてよい語（名詞化の「の」、助詞、依頼の言い方）
  //
  // 例：「の」「のやつ」「で」「を」「にする」「にします」「でお願い」「でお願いします」「ください」「で頼む」
  static const String _tail =
      '(?:の(?:やつ|もの|商品|店舗|店|ほう|方)?)?'
      '(?:にする|にします|にして|で|を|に)?'
      '(?:お願い(?:します|いたします)?|ください|頼む|頼みます)?';

  // 「2番目」「二つ目」「3個目」（数字は1〜9。全角数字は正規化で半角になる）
  static final RegExp _numbered = _build('([1-9一二三四五六七八九])(?:番目|番め|ばんめ|個目|個め|こめ|つ目|つめ)');

  // 「ひとつ目」「ふたつ目」…
  static final RegExp _counted = _build('(ひとつ|ふたつ|みっつ|よっつ|いつつ|むっつ|ななつ|やっつ|ここのつ)(?:目|め)');

  // 「一番上」「いちばん上」「最初」「先頭」
  static final RegExp _first = _build('最初|先頭|(?:一|いち|1)(?:番|ばん)(?:上|うえ|最初|先頭)');

  // 「最後」「一番下」「いちばん下」
  static final RegExp _last = _build('最後|(?:一|いち|1)(?:番|ばん)(?:下|した|最後)');

  static const Map<String, int> _numerals = {
    '1': 1,
    '2': 2,
    '3': 3,
    '4': 4,
    '5': 5,
    '6': 6,
    '7': 7,
    '8': 8,
    '9': 9,
    '一': 1,
    '二': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };

  static const Map<String, int> _counters = {
    'ひとつ': 1,
    'ふたつ': 2,
    'みっつ': 3,
    'よっつ': 4,
    'いつつ': 5,
    'むっつ': 6,
    'ななつ': 7,
    'やっつ': 8,
    'ここのつ': 9,
  };

  // 序数の表現 [head] ＋ 付随語だけの文字列に完全一致する正規表現
  static RegExp _build(String head) => RegExp('^(?:$head)$_tail\$');

  /// 発話 [text] が選択肢の何番目を指しているかを、0 始まりの index で返す
  ///
  /// [count] は選択肢の件数。序数でない発話・序数以外の内容が多い発話・範囲外
  /// （0 以下、または [count] を超える）のときは null。
  static int? resolve(String text, int count) {
    if (count < 1) {
      return null;
    }
    final normalized = StubOrderAssistantGateway.normalizeText(text).replaceAll(_ignored, '');
    final position = _position(normalized, count);
    if (position == null || position < 1 || position > count) {
      return null;
    }
    return position - 1;
  }

  // 正規化済みの発話が指す位置（1 始まり）。序数でなければ null
  static int? _position(String normalized, int count) {
    if (_first.hasMatch(normalized)) {
      return 1;
    }
    if (_last.hasMatch(normalized)) {
      return count;
    }
    final numeral = _numbered.firstMatch(normalized)?.group(1);
    if (numeral != null) {
      return _numerals[numeral];
    }
    final counter = _counted.firstMatch(normalized)?.group(1);
    return counter == null ? null : _counters[counter];
  }
}
