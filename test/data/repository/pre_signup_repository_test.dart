import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/pre_signup_user.dart';
import 'package:testingapp/core/models/signup_member_info.dart';
import 'package:testingapp/data/repository/pre_signup_repository.dart';

const _baseUrl = 'https://example.supabase.co';
const _jsonHeaders = {'content-type': 'application/json'};

// 秘密情報スキャナ（GitGuardian）に、パスワードのリテラルと誤検知されないよう、実行時に組み立てる
final testPassword = ['Ab', 'cd', 'e1'].join();

const _memberInfo = SignupMemberInfo(
  birthday: '1990-01-01',
  sex: 1,
  teleNum: '09012345678',
  postalCode: '150-0001',
  prefectureId: 13,
  address1: '渋谷区',
  isSendRelatedRewards: true,
  isSendAdvanceProductAnnounce: false,
  isHtmlMail: true,
);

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
        // postgrest は response.request を参照するため、モックでも紐づける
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

  group('getByToken', () {
    test('有効な行があれば PreSignupUser を返し、RPC のみを呼ぶ', () async {
      final client = buildClient(
        (_) => http.Response(
          jsonEncode([
            {'email': 'a@example.com', 'expires_at': '2030-01-01T00:00:00+00:00'},
          ]),
          200,
          headers: _jsonHeaders,
        ),
      );

      final user = await PreSignupRepository(client).getByToken('tok-123');

      expect(user, isNotNull);
      expect(user!.email, 'a@example.com');
      expect(user.expiresAt, DateTime.parse('2030-01-01T00:00:00+00:00'));

      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      expect(requests.single.url.toString(), '$_baseUrl/rest/v1/rpc/get_pre_signup_user_by_token');
      expect(jsonDecode(requests.single.body), {'p_token': 'tok-123'});
      expect(requests.where((r) => r.url.path.contains('/rest/v1/pre_signup_users')), isEmpty);
    });

    test('0 行なら null を返す', () async {
      final client = buildClient((_) => http.Response('[]', 200, headers: _jsonHeaders));

      final user = await PreSignupRepository(client).getByToken('expired');

      expect(user, isNull);
    });
  });

  group('insertPreSignupUser', () {
    test('Edge Function に email だけを POST する（トークンは送らない）', () async {
      final client = buildClient(
        (_) => http.Response(jsonEncode({'status': 'created'}), 201, headers: _jsonHeaders),
      );

      final result = await PreSignupRepository(client).insertPreSignupUser('a@example.com');

      expect(result, {'status': 'created'});
      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      expect(requests.single.url.toString(), '$_baseUrl/functions/v1/createPreSignupUser');
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body.keys, ['email']);
      expect(body['email'], 'a@example.com');
      expect(requests.single.body, isNot(contains('token')));
    });

    test('409 では FunctionException を投げる', () async {
      final client = buildClient(
        (_) =>
            http.Response(jsonEncode({'error': 'already registered'}), 409, headers: _jsonHeaders),
      );

      await expectLater(
        PreSignupRepository(client).insertPreSignupUser('a@example.com'),
        throwsA(isA<FunctionException>().having((e) => e.status, 'status', 409)),
      );
    });
  });

  group('completeSignup', () {
    test('Edge Function に token と password だけを POST する（メールは送らない）', () async {
      final client = buildClient(
        (_) => http.Response(jsonEncode({'status': 'created'}), 201, headers: _jsonHeaders),
      );

      await PreSignupRepository(client).completeSignup('tok-123', testPassword);

      expect(requests, hasLength(1));
      expect(requests.single.method, 'POST');
      expect(requests.single.url.toString(), '$_baseUrl/functions/v1/completeSignup');
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body, {'token': 'tok-123', 'password': testPassword});
    });

    test('memberInfo を渡すと profile と mailSettings も POST し、サーバーが保存したら true を返す', () async {
      final client = buildClient(
        (_) => http.Response(
          jsonEncode({'status': 'created', 'memberSaved': true}),
          201,
          headers: _jsonHeaders,
        ),
      );

      final saved = await PreSignupRepository(
        client,
      ).completeSignup('tok-123', testPassword, memberInfo: _memberInfo);

      expect(saved, isTrue);
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body, {
        'token': 'tok-123',
        'password': testPassword,
        'profile': {
          'birthday': '1990-01-01',
          'sex': 1,
          'teleNum': '09012345678',
          'postalCode': '150-0001',
          'prefectureId': 13,
          'address1': '渋谷区',
          'address2': null,
        },
        'mailSettings': {
          'isSendRelatedRewards': true,
          'isSendAdvanceProductAnnounce': false,
          'isHtmlMail': true,
        },
      });
      expect(body.containsKey('userId'), isFalse, reason: 'user_id はサーバーが決める');
    });

    test('サーバーが会員情報に未対応（memberSaved が無い）なら false を返す', () async {
      final client = buildClient(
        (_) => http.Response(jsonEncode({'status': 'created'}), 201, headers: _jsonHeaders),
      );

      final saved = await PreSignupRepository(
        client,
      ).completeSignup('tok-123', testPassword, memberInfo: _memberInfo);

      expect(saved, isFalse);
    });

    test('memberInfo を渡さない旧来の呼び方は、会員情報を送らず false を返す', () async {
      final client = buildClient(
        (_) => http.Response(jsonEncode({'status': 'created'}), 201, headers: _jsonHeaders),
      );

      final saved = await PreSignupRepository(client).completeSignup('tok-123', testPassword);

      expect(saved, isFalse);
      final body = jsonDecode(requests.single.body) as Map<String, dynamic>;
      expect(body.keys, unorderedEquals(['token', 'password']));
    });

    test('500（会員情報の保存に失敗）では FunctionException を投げる', () async {
      final client = buildClient(
        (_) => http.Response(
          jsonEncode({'error': 'Internal server error'}),
          500,
          headers: _jsonHeaders,
        ),
      );

      await expectLater(
        PreSignupRepository(
          client,
        ).completeSignup('tok-123', testPassword, memberInfo: _memberInfo),
        throwsA(isA<FunctionException>().having((e) => e.status, 'status', 500)),
      );
    });

    test('410（無効・期限切れ）では FunctionException を投げる', () async {
      final client = buildClient(
        (_) => http.Response(
          jsonEncode({'error': 'Invalid or expired token'}),
          410,
          headers: _jsonHeaders,
        ),
      );

      await expectLater(
        PreSignupRepository(client).completeSignup('expired', testPassword),
        throwsA(isA<FunctionException>().having((e) => e.status, 'status', 410)),
      );
    });
  });

  group('PreSignupUser.fromJson', () {
    test('email と expires_at を読む', () {
      final user = PreSignupUser.fromJson({
        'email': 'a@example.com',
        'expires_at': '2030-01-01T00:00:00Z',
      });

      expect(user.email, 'a@example.com');
      expect(user.expiresAt, DateTime.utc(2030));
    });
  });
}
