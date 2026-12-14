import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/data/repository/user_fcm_tokens.dart';

void main() {
  const userId = 'user-1';
  const deviceId = 'device-A';

  late List<http.Request> requests;
  late Object responseBody;
  late UserFcmTokenRepository repository;

  http.Response jsonResponse(http.Request request) {
    return http.Response(
      jsonEncode(responseBody),
      200,
      headers: <String, String>{'content-type': 'application/json'},
      request: request,
    );
  }

  setUp(() {
    requests = <http.Request>[];
    responseBody = <Object>[];
    final httpClient = MockClient((request) async {
      requests.add(request);
      return jsonResponse(request);
    });
    // 実ネットワークには出さず、送られたリクエスト（絞り込み条件）だけを検証する
    final supabase = SupabaseClient('http://localhost:54321', 'anon-key', httpClient: httpClient);
    repository = UserFcmTokenRepository(supabase);
  });

  group('UserFcmTokenRepository.getNotificationStatus', () {
    test('user_id と device_id の両方で絞り込むこと', () async {
      responseBody = <Map<String, dynamic>>[
        <String, dynamic>{'is_notify': true},
      ];

      await repository.getNotificationStatus(userId: userId, deviceId: deviceId);

      final query = requests.single.url.queryParameters;
      expect(requests.single.method, 'GET');
      expect(query['user_id'], 'eq.$userId');
      expect(query['device_id'], 'eq.$deviceId');
    });

    test('この端末の行があれば、その is_notify を返すこと', () async {
      responseBody = <Map<String, dynamic>>[
        <String, dynamic>{'is_notify': false},
      ];

      final status = await repository.getNotificationStatus(userId: userId, deviceId: deviceId);

      expect(status, isNotNull);
      expect(status!.isNotify, isFalse);
    });

    test('この端末の行が無ければ null を返すこと', () async {
      responseBody = <Object>[];

      final status = await repository.getNotificationStatus(userId: userId, deviceId: deviceId);

      expect(status, isNull);
    });
  });

  group('UserFcmTokenRepository.updateNotificationStatus', () {
    test('user_id と device_id の両方で絞り込み、他の端末の行を更新しないこと', () async {
      responseBody = <Map<String, dynamic>>[
        <String, dynamic>{'device_id': deviceId},
      ];

      await repository.updateNotificationStatus(userId: userId, deviceId: deviceId, status: false);

      final request = requests.single;
      final query = request.url.queryParameters;
      expect(request.method, 'PATCH');
      expect(query['user_id'], 'eq.$userId');
      expect(query['device_id'], 'eq.$deviceId');
      expect(jsonDecode(request.body), <String, dynamic>{'is_notify': false});
    });

    test('更新できたら true を返すこと', () async {
      responseBody = <Map<String, dynamic>>[
        <String, dynamic>{'device_id': deviceId},
      ];

      final updated = await repository.updateNotificationStatus(
        userId: userId,
        deviceId: deviceId,
        status: true,
      );

      expect(updated, isTrue);
    });

    test('この端末の行が無く何も更新されなければ false を返すこと', () async {
      responseBody = <Object>[];

      final updated = await repository.updateNotificationStatus(
        userId: userId,
        deviceId: deviceId,
        status: true,
      );

      expect(updated, isFalse);
    });
  });

  group('UserFcmTokenRepository.clearFcmToken', () {
    test('この端末の行の fcm_token だけを null にし、行の削除や is_notify の更新をしないこと', () async {
      responseBody = <Map<String, dynamic>>[
        <String, dynamic>{'device_id': deviceId},
      ];

      await repository.clearFcmToken(userId, deviceId);

      final request = requests.single;
      final query = request.url.queryParameters;
      expect(request.method, 'PATCH', reason: '行を消す DELETE ではなく更新');
      expect(query['user_id'], 'eq.$userId');
      expect(query['device_id'], 'eq.$deviceId', reason: '他の端末の行は触らない');
      expect(jsonDecode(request.body), <String, dynamic>{'fcm_token': null});
    });
  });
}
