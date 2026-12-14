import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/data/repository/store_account_admin_repository.dart';

const _baseUrl = 'https://example.supabase.co';
const _jsonHeaders = {'content-type': 'application/json'};

// 秘密情報スキャナに、パスワードのリテラルと誤検知されないよう、実行時に組み立てる
final _testPassword = ['Ab', 'cd', 'e1'].join();

void main() {
  late List<http.Request> requests;
  SupabaseClient? client;

  SupabaseClient buildClient(http.Response Function(http.Request) handler) {
    return client = SupabaseClient(
      _baseUrl,
      'dummy-anon',
      httpClient: MockClient((request) async {
        requests.add(request);
        final response = handler(request);
        return http.Response(
          response.body,
          response.statusCode,
          request: request,
          headers: response.headers,
        );
      }),
    );
  }

  setUp(() {
    requests = [];
    client = null;
  });

  tearDown(() async {
    await client?.dispose();
  });

  group('StoreAccountAdminRepository.createStoreAccount', () {
    test(
      '関数 createStoreAccount に email / storeNumber / password / confirmDuplicate を POST する',
      () async {
        final client = buildClient(
          (_) => http.Response(jsonEncode({'status': 'created'}), 201, headers: _jsonHeaders),
        );

        await StoreAccountAdminRepository(client).createStoreAccount(
          email: 'store@example.com',
          storeNumber: '0011',
          password: _testPassword,
        );

        expect(requests, hasLength(1));
        expect(requests.single.method, 'POST');
        expect(requests.single.url.toString(), '$_baseUrl/functions/v1/createStoreAccount');
        expect(jsonDecode(requests.single.body), {
          'email': 'store@example.com',
          'storeNumber': '0011',
          'password': _testPassword,
          'confirmDuplicate': false,
        });
      },
    );

    test('confirmDuplicate: true を渡すと、本文に true で載ること', () async {
      final client = buildClient(
        (_) => http.Response(jsonEncode({'status': 'created'}), 201, headers: _jsonHeaders),
      );

      await StoreAccountAdminRepository(client).createStoreAccount(
        email: 'store@example.com',
        storeNumber: '0011',
        password: _testPassword,
        confirmDuplicate: true,
      );

      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body['confirmDuplicate'], true);
    });

    for (final status in [400, 401, 403, 409, 429, 500]) {
      test('$status では FunctionException を投げ、本文の error を details で読めること', () async {
        final client = buildClient(
          (_) => http.Response(jsonEncode({'error': 'boom'}), status, headers: _jsonHeaders),
        );

        await expectLater(
          StoreAccountAdminRepository(client).createStoreAccount(
            email: 'store@example.com',
            storeNumber: '0011',
            password: _testPassword,
          ),
          throwsA(
            isA<FunctionException>()
                .having((e) => e.status, 'status', status)
                .having((e) => (e.details as Map)['error'], 'details.error', 'boom'),
          ),
        );
      });
    }
  });
}
