import 'package:envied/envied.dart';

part 'env.g.dart';

@Envied(path: '.env')
final class Env {
  @EnviedField(varName: 'SUPABASE_URL', obfuscate: true)
  static String supabaseUrl = _Env.supabaseUrl;

  @EnviedField(varName: 'SUPABASE_ANON_KEY', obfuscate: true)
  static String supabaseAnonKey = _Env.supabaseAnonKey;

  @EnviedField(varName: 'STARBUCKS_WEB_URL', obfuscate: true)
  static String starbucksWebUrl = _Env.starbucksWebUrl;

  @EnviedField(varName: 'FIREBASE_HOSTING_DOMAIN', obfuscate: true)
  static String firebaseHostingDomain = _Env.firebaseHostingDomain;

  // 会話注文の発話解釈サーバー（Supabase Edge Function の orderAssistant）のベースURL。
  // 未設定（空）の場合はサーバーを使わず、アプリ内のスタブで解釈する。
  // 既存の .env や CI で生成する .env に無くてもビルドできるよう既定値を空にしている。
  @EnviedField(varName: 'ORDER_ASSISTANT_URL', obfuscate: true, defaultValue: '')
  static String orderAssistantUrl = _Env.orderAssistantUrl;
}
