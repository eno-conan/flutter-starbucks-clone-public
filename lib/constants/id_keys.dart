import '../app/env/env.dart';

/// 定数クラス
class AppConstants {
  //supabase
  static late final String supabaseUrl;
  static late final String supabaseAnonKey;
  // other project web page
  static late final String starbucksWebUrl;
  static late final String firebaseHostingDomain;

  static Future<void> initialize() async {
    supabaseUrl = Env.supabaseUrl;
    starbucksWebUrl = Env.starbucksWebUrl;
    supabaseAnonKey = Env.supabaseAnonKey;
    firebaseHostingDomain = Env.firebaseHostingDomain;
  }
}
