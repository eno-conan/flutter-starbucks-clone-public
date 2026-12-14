import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/awaiting_pickup_mobileorder.dart';
import 'package:testingapp/data/repository/order.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/home/widgets/mobileorder.dart';

class _MockOrderRepository extends Mock implements OrderRepository {}

class _MockUser extends Mock implements User {}

User _user(String id) {
  final user = _MockUser();
  when(() => user.id).thenReturn(id);
  return user;
}

AwaitingPickupOrder _order(String pickupNumber) =>
    AwaitingPickupOrder(pickupNumber: pickupNumber, createdAt: DateTime.now(), storeName: 'テスト店');

Widget _app(_MockOrderRepository repository, Stream<User?> authEvents) {
  return ProviderScope(
    overrides: [
      orderRepositoryProvider.overrideWithValue(repository),
      authStateProvider.overrideWith((ref) => authEvents),
    ],
    child: MaterialApp(
      // テストの代替フォントは行が高く、高さ 250 固定の「受取番号」表示がはみ出すため、文字を少し小さくする
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(textScaler: const TextScaler.linear(0.8)),
        child: child!,
      ),
      home: const Scaffold(body: HomeMobileOrderSection()),
    ),
  );
}

void main() {
  group('HomeMobileOrderSection', () {
    late _MockOrderRepository repository;
    late StreamController<User?> authEvents;

    setUp(() {
      repository = _MockOrderRepository();
      authEvents = StreamController<User?>();
      // 購読されなかった StreamController の close() は完了しないため、待たない
      addTearDown(() => unawaited(authEvents.close()));
      when(() => repository.getLatestAwaitingOrder()).thenAnswer((_) async => _order('A-101'));
    });

    testWidgets('未ログインの場合は、注文を問い合わせず、受取番号を表示しないこと', (tester) async {
      // Act
      await tester.pumpWidget(_app(repository, Stream<User?>.value(null)));
      await tester.pumpAndSettle();

      // Assert
      verifyNever(() => repository.getLatestAwaitingOrder());
      expect(find.text('A-101'), findsNothing);
      expect(find.text('オーダーする'), findsOneWidget);
    });

    testWidgets('ログインした後に読み込み、受取待ちの注文を表示すること', (tester) async {
      // Arrange
      await tester.pumpWidget(_app(repository, authEvents.stream));
      authEvents.add(null);
      await tester.pumpAndSettle();
      verifyNever(() => repository.getLatestAwaitingOrder());

      // Act
      authEvents.add(_user('user-1'));
      await tester.pumpAndSettle();

      // Assert
      verify(() => repository.getLatestAwaitingOrder()).called(1);
      expect(find.text('A-101'), findsOneWidget);
    });

    testWidgets('同じユーザーの認証イベント（トークン更新）では読み直さないこと', (tester) async {
      // Arrange
      await tester.pumpWidget(_app(repository, authEvents.stream));
      authEvents.add(_user('user-1'));
      await tester.pumpAndSettle();

      // Act
      authEvents.add(_user('user-1'));
      await tester.pumpAndSettle();

      // Assert
      verify(() => repository.getLatestAwaitingOrder()).called(1);
      expect(find.text('A-101'), findsOneWidget);
    });

    testWidgets('ログアウトしたら、受取番号の表示が消えること', (tester) async {
      // Arrange
      await tester.pumpWidget(_app(repository, authEvents.stream));
      authEvents.add(_user('user-1'));
      await tester.pumpAndSettle();
      expect(find.text('A-101'), findsOneWidget);

      // Act
      authEvents.add(null);
      await tester.pumpAndSettle();

      // Assert
      expect(find.text('A-101'), findsNothing);
      expect(find.text('オーダーする'), findsOneWidget);
    });

    testWidgets('別のユーザーでログインし直したら、読み直して表示を入れ替えること', (tester) async {
      // Arrange
      await tester.pumpWidget(_app(repository, authEvents.stream));
      authEvents.add(_user('user-1'));
      await tester.pumpAndSettle();
      expect(find.text('A-101'), findsOneWidget);
      when(() => repository.getLatestAwaitingOrder()).thenAnswer((_) async => _order('B-202'));

      // Act
      authEvents.add(_user('user-2'));
      await tester.pumpAndSettle();

      // Assert
      verify(() => repository.getLatestAwaitingOrder()).called(2);
      expect(find.text('A-101'), findsNothing);
      expect(find.text('B-202'), findsOneWidget);
    });

    testWidgets('読み込み中にユーザーが変わったら、古い結果で上書きしないこと', (tester) async {
      // Arrange: user-1 の読み込みを保留にする
      final pending = Completer<AwaitingPickupOrder?>();
      when(() => repository.getLatestAwaitingOrder()).thenAnswer((_) => pending.future);
      await tester.pumpWidget(_app(repository, authEvents.stream));
      authEvents.add(_user('user-1'));
      await tester.pump();

      // Act: ログアウトしてから、user-1 の結果が返る
      authEvents.add(null);
      await tester.pump();
      pending.complete(_order('A-101'));
      await tester.pumpAndSettle();

      // Assert
      expect(find.text('A-101'), findsNothing);
    });

    testWidgets('認証が読み込み中の間は、何も表示せず問い合わせず、ユーザーが分かったら読み込むこと', (tester) async {
      // Arrange: まだ何も流さない（認証が loading）
      await tester.pumpWidget(_app(repository, authEvents.stream));
      await tester.pump();

      // Assert: 「オーダーする」が一瞬出る点滅をしない
      expect(find.text('オーダーする'), findsNothing);
      expect(find.text('A-101'), findsNothing);
      verifyNever(() => repository.getLatestAwaitingOrder());

      // Act
      authEvents.add(_user('user-1'));
      await tester.pumpAndSettle();

      // Assert
      verify(() => repository.getLatestAwaitingOrder()).called(1);
      expect(find.text('A-101'), findsOneWidget);
      expect(find.text('オーダーする'), findsNothing);
    });

    testWidgets('未ログインで起動したら、認証の読み込み後に「オーダーする」を表示すること', (tester) async {
      // Arrange
      await tester.pumpWidget(_app(repository, authEvents.stream));
      await tester.pump();
      expect(find.text('オーダーする'), findsNothing);

      // Act: 未ログインを流す
      authEvents.add(null);
      await tester.pumpAndSettle();

      // Assert
      expect(find.text('オーダーする'), findsOneWidget);
      verifyNever(() => repository.getLatestAwaitingOrder());
    });

    testWidgets('user-1 から user-2 に直接変わったら読み直し、user-1 の古い応答は採用しないこと', (tester) async {
      // Arrange: 応答の順序を Completer で作る
      final first = Completer<AwaitingPickupOrder?>();
      final second = Completer<AwaitingPickupOrder?>();
      final responses = [first, second];
      when(
        () => repository.getLatestAwaitingOrder(),
      ).thenAnswer((_) => responses.removeAt(0).future);
      await tester.pumpWidget(_app(repository, authEvents.stream));
      authEvents.add(_user('user-1'));
      await tester.pump();

      // Act: user-1 の応答の前に user-2 へ変わり、user-2 の応答のあとに user-1 の応答が返る
      authEvents.add(_user('user-2'));
      await tester.pump();
      second.complete(_order('B-202'));
      await tester.pumpAndSettle();
      first.complete(_order('A-101'));
      await tester.pumpAndSettle();

      // Assert
      verify(() => repository.getLatestAwaitingOrder()).called(2);
      expect(find.text('B-202'), findsOneWidget);
      expect(find.text('A-101'), findsNothing);
    });
  });
}
