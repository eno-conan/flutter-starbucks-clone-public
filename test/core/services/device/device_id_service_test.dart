import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/core/services/device/device_id_service.dart';

void main() {
  // UUID v4: 13桁目が 4、17桁目が 8/9/a/b
  final uuidV4Pattern = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
  );

  group('DeviceIdService.getDeviceId', () {
    // 生成したIDは static に保持されるため、同じテスト実行の中でやり直せるのは1回だけ。
    // そのため「初回 → 同時呼び出し → 2回目以降」を1つのシナリオとして順に確かめる。
    test('初回は UUID v4 を1つだけ生成して保存し、同時に呼んでも2回目以降も同じ値を返すこと', () async {
      // Arrange: 保存済みのIDが無い端末
      final stored = <String, String>{};
      FlutterSecureStorage.setMockInitialValues(stored);
      final service = DeviceIdService();

      // Act: 初回に同時に複数回呼ぶ（ログイン直後に複数の処理がIDを欲しがる状況）
      final ids = await Future.wait(<Future<String>>[
        service.getDeviceId(),
        service.getDeviceId(),
        service.getDeviceId(),
      ]);
      final later = await service.getDeviceId();

      // Assert
      expect(ids.first, matches(uuidV4Pattern));
      expect(ids.toSet(), hasLength(1), reason: '同時に呼んでもIDが二重生成されない');
      expect(stored, <String, String>{'device_id': ids.first}, reason: '生成したIDがストレージに保存される');
      expect(later, ids.first, reason: '2回目以降は同じ値を返す');
    });
  });
}
