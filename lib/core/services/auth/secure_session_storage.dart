import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Supabase セッションを暗号化ストレージに保存するカスタム LocalStorage
///
/// デフォルトの SharedPreferences（平文）ではなく flutter_secure_storage を使用し、
/// Android では EncryptedSharedPreferences、iOS では Keychain にセッションを保存する。
class SecureSessionStorage extends LocalStorage {
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );
  static const _key = 'supabase_session';

  @override
  Future<void> initialize() async {}

  @override
  Future<String?> accessToken() async => _storage.read(key: _key);

  @override
  Future<bool> hasAccessToken() async => _storage.containsKey(key: _key);

  @override
  Future<void> persistSession(String persistSessionString) async =>
      _storage.write(key: _key, value: persistSessionString);

  @override
  Future<void> removePersistedSession() async => _storage.delete(key: _key);
}
