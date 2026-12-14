import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/constants/provided_status.dart';
import 'package:testingapp/data/repository/store_order_repository.dart';

void main() {
  const orderId = 'ORDER-1';

  late List<http.Request> requests;
  late http.Response Function(http.Request request) respond;
  late StoreOrderRepository repository;

  http.Response errorResponse(http.Request request, int status, String code) {
    return http.Response(
      jsonEncode(<String, dynamic>{
        'code': code,
        'message': 'error',
        'details': null,
        'hint': null,
      }),
      status,
      headers: <String, String>{'content-type': 'application/json'},
      request: request,
    );
  }

  setUp(() {
    requests = <http.Request>[];
    // 既定は RETURNS void の成功応答（PostgREST は本文なしの 204 を返す）
    respond = (request) => http.Response('', 204, request: request);
    final httpClient = MockClient((request) async {
      requests.add(request);
      return respond(request);
    });
    // 実ネットワークには出さず、送られたリクエストだけを検証する
    final supabase = SupabaseClient('http://localhost:54321', 'anon-key', httpClient: httpClient);
    repository = StoreOrderRepository(supabase);
  });

  group('StoreOrderRepository.updateProvidedStatus', () {
    group('許可する遷移', () {
      final allowed = <(ProvidedStatus, ProvidedStatus)>[
        (ProvidedStatus.pending, ProvidedStatus.preparing),
        (ProvidedStatus.preparing, ProvidedStatus.provided),
      ];

      for (final (from, to) in allowed) {
        test('${from.statusValue} -> ${to.statusValue} は、RPC を from と to を渡して呼ぶこと', () async {
          // Act
          await repository.updateProvidedStatus(orderId, from: from, to: to);

          // Assert
          final request = requests.single;
          expect(request.method, 'POST');
          expect(request.url.path, '/rest/v1/rpc/update_store_order_status');
          expect(jsonDecode(request.body), <String, dynamic>{
            'p_order_id': orderId,
            'p_from': from.statusValue,
            'p_to': to.statusValue,
          });
        });

        test('${from.statusValue} -> ${to.statusValue} は、本文が JSON の null の応答でも成功すること', () async {
          // Arrange
          respond = (request) => http.Response(
            'null',
            200,
            headers: <String, String>{'content-type': 'application/json'},
            request: request,
          );

          // Act & Assert
          await repository.updateProvidedStatus(orderId, from: from, to: to);
          expect(requests, hasLength(1));
        });
      }
    });

    group('DB のエラー', () {
      for (final code in <String>['P0002', '55000']) {
        test('$code は StateError になること', () async {
          // Arrange
          respond = (request) => errorResponse(request, 400, code);

          // Act & Assert
          await expectLater(
            repository.updateProvidedStatus(
              orderId,
              from: ProvidedStatus.pending,
              to: ProvidedStatus.preparing,
            ),
            throwsStateError,
          );
          expect(requests, hasLength(1), reason: 'RPC は送られている');
        });
      }

      for (final code in <String>['42501', '22023']) {
        test('$code は StateError にならず、PostgrestException のまま伝わること', () async {
          // Arrange
          respond = (request) => errorResponse(request, 400, code);

          // Act
          final future = repository.updateProvidedStatus(
            orderId,
            from: ProvidedStatus.pending,
            to: ProvidedStatus.preparing,
          );

          // Assert
          await expectLater(
            future,
            throwsA(isA<PostgrestException>().having((e) => e.code, 'code', code)),
          );
        });
      }

      test('HTTP ステータスではなく code で判定すること（P0002 が 500 で返っても StateError）', () async {
        // Arrange
        respond = (request) => errorResponse(request, 500, 'P0002');

        // Act & Assert
        await expectLater(
          repository.updateProvidedStatus(
            orderId,
            from: ProvidedStatus.pending,
            to: ProvidedStatus.preparing,
          ),
          throwsStateError,
        );
      });
    });

    group('許可しない遷移は、通信の前に ArgumentError', () {
      for (final from in ProvidedStatus.values) {
        for (final to in ProvidedStatus.values) {
          final isAllowed =
              (from == ProvidedStatus.pending && to == ProvidedStatus.preparing) ||
              (from == ProvidedStatus.preparing && to == ProvidedStatus.provided);
          if (isAllowed) {
            continue;
          }

          test('${from.statusValue} -> ${to.statusValue}', () async {
            await expectLater(
              repository.updateProvidedStatus(orderId, from: from, to: to),
              throwsArgumentError,
            );
            expect(requests, isEmpty, reason: '通信しない');
          });
        }
      }
    });
  });
}
