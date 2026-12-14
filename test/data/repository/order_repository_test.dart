import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/constants/provided_status.dart';
import 'package:testingapp/data/repository/order.dart';

void main() {
  const userId = 'user-1';

  late List<http.Request> requests;
  late SupabaseClient supabase;
  late OrderRepository repository;

  // 通信なしで、ログイン済みの状態にする（setInitialSession はネットワークを使わない）
  Future<void> signIn() async {
    await supabase.auth.setInitialSession(
      jsonEncode(<String, dynamic>{
        'access_token': 'dummy-access-token',
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'dummy-refresh-token',
        'user': <String, dynamic>{
          'id': userId,
          'aud': 'authenticated',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-01-01T00:00:00Z',
        },
      }),
    );
  }

  setUp(() {
    requests = <http.Request>[];
    final httpClient = MockClient((request) async {
      requests.add(request);
      return http.Response(
        jsonEncode(<Map<String, dynamic>>[
          <String, dynamic>{
            'pickup_number': '123',
            'created_at': '2026-11-13T09:00:00Z',
            'stores': <String, dynamic>{'store_name': 'テスト店'},
          },
        ]),
        200,
        headers: <String, String>{'content-type': 'application/json'},
        request: request,
      );
    });
    // 実ネットワークには出さず、送られたリクエストだけを検証する
    supabase = SupabaseClient('http://localhost:54321', 'anon-key', httpClient: httpClient);
    repository = OrderRepository(supabase);
    // setInitialSession が張る自動更新のタイマーを残さない
    addTearDown(supabase.dispose);
  });

  group('OrderRepository.getLatestAwaitingOrder', () {
    test('未ログインの場合は、orders を問い合わせず null を返すこと', () async {
      // Act
      final result = await repository.getLatestAwaitingOrder();

      // Assert
      expect(result, isNull);
      expect(requests, isEmpty);
    });

    test('ログイン済みの場合は、自分の user_id と受取待ちで絞って問い合わせること', () async {
      // Arrange
      await signIn();

      // Act
      final result = await repository.getLatestAwaitingOrder();

      // Assert
      final request = requests.single;
      expect(request.url.path, '/rest/v1/orders');
      expect(request.url.queryParameters['user_id'], 'eq.$userId');
      expect(
        request.url.queryParameters['provided_status'],
        'eq.${ProvidedStatus.pending.statusValue}',
      );
      expect(result?.pickupNumber, '123');
      expect(result?.storeName, 'テスト店');
    });
  });
}
