import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/services/logger_service.dart';

/// パスキー登録の提案を出してよいかを判定するサービス
///
/// ログイン直後は提案の好機だが、断った人に毎回出せば単なる邪魔になる。
/// 「後で」を選んだ回数に応じて再提案までの間隔を空け、既定の回数を超えたら
/// 二度と提案しない。断り続けた人も設定画面からいつでも登録できる。
///
/// 「このアプリ起動で提案済みか」を保持するため、アプリ全体で
/// 1インスタンスを共有すること（`passkeyPromptPolicyProvider` 経由で取得する）。
class PasskeyPromptPolicy {
  PasskeyPromptPolicy(this._supabase);

  final SupabaseClient _supabase;

  /// 「後で」を選んだ回数に対応する、再提案までの間隔
  ///
  /// 期限そのものは保存せず、「断った日時 + ここで決めた間隔」を毎回計算する。
  /// こうしておくと間隔を変更したとき、既に断っている利用者にも新しい値が効く。
  ///
  /// 1回目を断られたら7日、2回目を断られたら30日空け、3回目を断られたら
  /// 以降は提案しない（＝リストの要素数が、間隔を空けて再提案する上限回数）。
  static const List<Duration> _snoozeDurations = <Duration>[Duration(days: 7), Duration(days: 30)];

  /// 断った日時（エポックミリ秒）を保存するキーの接頭辞
  ///
  /// 1台を複数アカウントで使う場合に、片方の判断がもう片方へ漏れないよう
  /// ユーザーIDごとに分ける。
  static const String _snoozedAtKeyPrefix = 'passkey_prompt_snoozed_at_';

  /// 断った回数を保存するキーの接頭辞
  static const String _snoozeCountKeyPrefix = 'passkey_prompt_snooze_count_';

  /// このアプリ起動で提案の判定に入ったか
  ///
  /// ホーム画面は再生成されることも、生成されずに再表示されることもあるため、
  /// 画面側のフラグでは同一起動中の重複提案を防げない。
  bool _hasPromptedInThisLaunch = false;

  /// いま提案してよければ true を返す
  ///
  /// 端末がパスキーに対応しているか、既に登録済みかは呼び出し側で判定する。
  /// ここではローカルに保存した「断った履歴」だけを見る。
  ///
  /// 判定に入った時点で「この起動では提案済み」と記録する。ホーム画面は
  /// 着地時と認証状態の変化の両方を起点に呼ぶため、記録を後回しにすると
  /// 2つの経路が同時に判定を通り、ダイアログが二重に出る。
  Future<bool> tryStartPrompt() async {
    if (_hasPromptedInThisLaunch) {
      return false;
    }
    _hasPromptedInThisLaunch = true;

    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      return false;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final declinedCount = prefs.getInt('$_snoozeCountKeyPrefix$userId') ?? 0;

      if (declinedCount > _snoozeDurations.length) {
        // 間隔を空けて出し直しても断られたので、以降は設定画面からの登録に任せる
        return false;
      }
      if (declinedCount == 0) {
        return true;
      }

      final snoozedAtMillis = prefs.getInt('$_snoozedAtKeyPrefix$userId');
      if (snoozedAtMillis == null) {
        // 回数だけが残っている（保存が途中で失敗した）場合は提案を止めない
        return true;
      }

      final resumeAt = DateTime.fromMillisecondsSinceEpoch(
        snoozedAtMillis,
      ).add(_snoozeDurations[declinedCount - 1]);
      return DateTime.now().isAfter(resumeAt);
    } catch (error) {
      // 判定できないときは提案しない。出せなかった機会損失より、
      // 断ったはずの人に繰り返し出すほうが害が大きい。
      LoggerService.warn('パスキー登録提案の判定に失敗しました', error);
      return false;
    }
  }

  /// 提案を断られたことを記録する
  ///
  /// 「後で」を選んだ場合だけでなく、ダイアログを閉じられた場合や
  /// OS のパスキー UI をキャンセルされた場合も断りとして扱う。
  /// 無視されたのに翌日また出るのが、利用者にとっては一番うるさい。
  Future<void> recordDeclined() async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final declinedCount = prefs.getInt('$_snoozeCountKeyPrefix$userId') ?? 0;
      await prefs.setInt('$_snoozeCountKeyPrefix$userId', declinedCount + 1);
      await prefs.setInt('$_snoozedAtKeyPrefix$userId', DateTime.now().millisecondsSinceEpoch);
    } catch (error) {
      // 記録できなくても提案自体は成立している。次回の起動で再度提案される。
      LoggerService.warn('パスキー登録提案の見送りを記録できませんでした', error);
    }
  }

  /// 断った履歴を消す（パスキーの登録が完了したとき）
  ///
  /// 登録済みなら一覧の判定で弾かれるため実害はないが、
  /// 不要になった記録を残さない。
  Future<void> clearSnooze() async {
    final userId = _supabase.auth.currentUser?.id;
    if (userId == null) {
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_snoozeCountKeyPrefix$userId');
      await prefs.remove('$_snoozedAtKeyPrefix$userId');
    } catch (error) {
      LoggerService.warn('パスキー登録提案の履歴を削除できませんでした', error);
    }
  }
}
