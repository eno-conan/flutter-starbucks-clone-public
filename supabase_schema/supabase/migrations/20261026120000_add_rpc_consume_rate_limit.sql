-- Issue #1146: 仮登録・メール重複チェックのレート制限を、アトミックな RPC にする
--
-- 変更前の問題:
--   Edge Function（createPreSignupUser / checkEmailExists）は、email_check_rate_limits の件数を
--   SELECT で数えてから、別の INSERT で記録していた。並行して届いたリクエストは、全員が
--   「上限未満」と判定して通り抜けるため、上限を超えられた（メール爆撃・総当たりの抑止にならない）。
--   checkEmailExists は、集計に失敗すると 0 件として通す（fail-open）作りだった。
--
-- このマイグレーション（関数の追加のみ。テーブルは変えない）:
--   consume_rate_limit(p_key, p_max, p_window_seconds) を追加する。
--   キーごとに pg_advisory_xact_lock で直列化し、集計と記録を 1 つのトランザクションで行う。
--   上限未満なら 1 件記録して true、上限以上なら記録せずに false を返す。
--   キーは email_check_rate_limits.ip_hash に入れる（IP のハッシュに限らず、呼び出し側が
--   名前空間つきのハッシュを渡す。例: メール単位は正規化したメールの SHA-256）。
--   service_role だけが実行できる（anon / authenticated は呼べない）。
--
-- 既存の行・テーブル・古い Edge Function への影響: なし（旧関数は件数を直接数えるだけで、この関数に依存しない）。
-- 適用順序: 本マイグレーション → Edge Function のデプロイ。

CREATE OR REPLACE FUNCTION public.consume_rate_limit(
  p_key            text,
  p_max            integer,
  p_window_seconds integer
)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_count integer;
BEGIN
  IF p_key IS NULL OR p_key = '' OR p_max IS NULL OR p_max < 1
     OR p_window_seconds IS NULL OR p_window_seconds < 1 THEN
    RAISE EXCEPTION 'invalid rate limit arguments' USING ERRCODE = '22023';
  END IF;

  -- 同じキーの集計と記録を直列化する（トランザクション終了で自動解放）
  PERFORM pg_advisory_xact_lock(hashtextextended('consume_rate_limit:' || p_key, 0));

  SELECT count(*) INTO v_count
  FROM public.email_check_rate_limits
  WHERE ip_hash = p_key
    AND created_at >= now() - make_interval(secs => p_window_seconds);

  IF v_count >= p_max THEN
    RETURN false;
  END IF;

  INSERT INTO public.email_check_rate_limits (ip_hash) VALUES (p_key);
  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.consume_rate_limit(text, integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.consume_rate_limit(text, integer, integer) TO service_role;

COMMENT ON FUNCTION public.consume_rate_limit(text, integer, integer) IS
  '指定キーの直近 p_window_seconds 秒の件数が p_max 未満なら 1 件記録して true、以上なら false。'
  'SECURITY DEFINER が必要な理由: email_check_rate_limits は RLS 有効でポリシーが無く、service_role 以外は'
  '読み書きできない。集計と記録を 1 トランザクションで行う（アトミック）ために関数にまとめ、'
  '実行権限を service_role に限る。';
