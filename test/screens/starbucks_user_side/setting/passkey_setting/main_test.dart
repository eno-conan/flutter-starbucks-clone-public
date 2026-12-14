import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/setting/passkey_setting/main.dart';
import 'package:testingapp/services/passkey_auth_service.dart';

import '../../../../helpers/tier1_screen.dart';

class _MockPasskeyAuthService extends Mock implements PasskeyAuthService {}

void main() {
  const addButtonLabel = 'この端末にパスキーを追加';

  late _MockPasskeyAuthService service;

  setUp(() {
    service = _MockPasskeyAuthService();
    when(() => service.isAvailable()).thenAnswer((_) async => true);
    when(() => service.list()).thenAnswer((_) async => <Passkey>[]);
  });

  group('PasskeySetting', () {
    testWidgets('「この端末にパスキーを追加」ボタンの文字が背景と4.5:1以上のコントラストで読めること', (tester) async {
      // Arrange: パスキーが使える端末で、登録済みが 0 件の状態
      await pumpScreen(
        tester,
        const PasskeySetting(),
        overrides: [passkeyAuthServiceProvider.overrideWithValue(service)],
      );

      // Act: 利用可否の判定と一覧取得が終わるまで待つ
      await tester.pumpAndSettle();

      // Assert: ボタンが押せる状態で表示され、文字が読める
      expect(find.text(addButtonLabel), findsOneWidget);
      await expectLater(
        tester,
        meetsGuideline(CustomMinimumContrastGuideline(finder: find.text(addButtonLabel))),
      );
    });
  });
}
