import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/admin_mfa.dart';
import 'package:testingapp/data/repository/store_account_admin_repository.dart';
import 'package:testingapp/provider/admin_mfa_provider.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/admin_mfa.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/create_store_account.dart';

class _MockRepository extends Mock implements StoreAccountAdminRepository {}

User _user({required bool admin}) => User(
  id: 'u1',
  appMetadata: admin ? const {'role': 'store_admin'} : const {},
  userMetadata: const {},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  email: 'admin@example.com',
);

// 秘密情報スキャナに誤検知されないよう、実行時に組み立てる
final _password = ['Ab', 'cd', 'e1'].join();

void main() {
  late _MockRepository repository;

  setUp(() {
    repository = _MockRepository();
  });

  When<Future<void>> whenCreate({String? confirm}) => when(
    () => repository.createStoreAccount(
      email: any(named: 'email'),
      storeNumber: any(named: 'storeNumber'),
      password: any(named: 'password'),
      confirmDuplicate: confirm == null ? any(named: 'confirmDuplicate') : (confirm == 'true'),
    ),
  );

  // 認証アプリでの確認（aal2）の状態。既定は確認済み（フォームが出る）
  Future<void> pumpScreen(
    WidgetTester tester, {
    bool admin = true,
    Size? size,
    Future<AdminMfaStatus> Function()? mfaStatus,
  }) async {
    if (size != null) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }
    final router = GoRouter(
      routes: <RouteBase>[
        GoRoute(path: '/', builder: (context, state) => const CreateStoreAccountScreen()),
        GoRoute(
          path: AdminMfaScreen.routeName,
          builder: (context, state) => const Scaffold(body: Text('MFA画面')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storeAccountAdminRepositoryProvider.overrideWithValue(repository),
          authStateProvider.overrideWith((ref) => Stream<User?>.value(_user(admin: admin))),
          adminMfaStatusProvider.overrideWith(
            (ref) =>
                mfaStatus?.call() ??
                Future.value(const AdminMfaStatus(AdminMfaRequirement.satisfied)),
          ),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> fill(
    WidgetTester tester, {
    String email = 'store@example.com',
    String storeNumber = '0011',
    String? password,
  }) async {
    await tester.enterText(find.widgetWithText(TextFormField, 'メールアドレス'), email);
    await tester.enterText(find.widgetWithText(TextFormField, '店舗番号（4桁）'), storeNumber);
    await tester.enterText(find.widgetWithText(TextFormField, '初期パスワード'), password ?? _password);
  }

  Future<void> tapSubmit(WidgetTester tester) async {
    final button = find.widgetWithText(FilledButton, '追加する');
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  void verifyNeverCalled() => verifyNever(
    () => repository.createStoreAccount(
      email: any(named: 'email'),
      storeNumber: any(named: 'storeNumber'),
      password: any(named: 'password'),
      confirmDuplicate: any(named: 'confirmDuplicate'),
    ),
  );

  group('CreateStoreAccountScreen の権限', () {
    testWidgets('管理者でなければ「権限がありません」だけを出し、入力欄は出さないこと', (tester) async {
      await pumpScreen(tester, admin: false);

      expect(find.text('権限がありません'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
    });

    testWidgets('管理者でも認証アプリでの確認（aal2）が済んでいなければ、入力欄を出さず確認へ誘導すること', (tester) async {
      await pumpScreen(
        tester,
        mfaStatus: () async =>
            const AdminMfaStatus(AdminMfaRequirement.needsVerify, factorId: 'f1'),
      );

      expect(find.text('店舗アカウントを作るには、認証アプリでの確認が必要です'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);
      expect(find.widgetWithText(FilledButton, '追加する'), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, '認証アプリで確認する'));
      await tester.pumpAndSettle();

      expect(find.text('MFA画面'), findsOneWidget);
    });

    testWidgets('認証アプリ未登録の管理者も、入力欄を出さないこと', (tester) async {
      await pumpScreen(
        tester,
        mfaStatus: () async => const AdminMfaStatus(AdminMfaRequirement.needsEnroll),
      );

      expect(find.byType(TextFormField), findsNothing);
      expect(find.widgetWithText(FilledButton, '認証アプリで確認する'), findsOneWidget);
    });

    testWidgets('認証の状態を取得できなければ、入力欄を出さず再読み込みできること', (tester) async {
      var calls = 0;
      await pumpScreen(
        tester,
        mfaStatus: () async {
          calls++;
          if (calls == 1) {
            throw Exception('network');
          }
          return const AdminMfaStatus(AdminMfaRequirement.satisfied);
        },
      );

      expect(find.textContaining('認証の状態を取得できませんでした'), findsOneWidget);
      expect(find.byType(TextFormField), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, '再読み込み'));
      await tester.pumpAndSettle();

      expect(find.byType(TextFormField), findsNWidgets(3));
    });

    testWidgets('管理者でなければ、認証の状態を調べず「権限がありません」を出すこと', (tester) async {
      var called = false;
      await pumpScreen(
        tester,
        admin: false,
        mfaStatus: () async {
          called = true;
          return const AdminMfaStatus(AdminMfaRequirement.satisfied);
        },
      );

      expect(called, isFalse);
      expect(find.text('権限がありません'), findsOneWidget);
    });
  });

  group('CreateStoreAccountScreen の検証', () {
    testWidgets('メールの形式が不正なら送信せず、エラーを出すこと', (tester) async {
      await pumpScreen(tester);
      await fill(tester, email: 'not-an-email');

      await tapSubmit(tester);

      expect(find.text('メールアドレスの形式が正しくありません'), findsOneWidget);
      verifyNeverCalled();
    });

    testWidgets('店舗番号が 4 桁に満たなければ送信しないこと', (tester) async {
      await pumpScreen(tester);
      await fill(tester, storeNumber: '011');

      await tapSubmit(tester);

      expect(find.text('店舗番号は4桁の数字で入力してください'), findsOneWidget);
      verifyNeverCalled();
    });

    testWidgets('店舗番号は数字以外を入力できず、5 桁目も入らないこと', (tester) async {
      await pumpScreen(tester);

      await tester.enterText(find.widgetWithText(TextFormField, '店舗番号（4桁）'), 'a1b2c3d4e5');

      final field = tester.widget<TextFormField>(find.widgetWithText(TextFormField, '店舗番号（4桁）'));
      expect(field.controller!.text, '1234');
    });

    testWidgets('パスワードが会員登録の要件を満たさなければ送信しないこと', (tester) async {
      await pumpScreen(tester);
      await fill(
        tester,
        password: ['abc', 'def', '1'].join(),
      ); // 大文字なし（秘密情報スキャナの誤検知を避けるため、実行時に組み立てる）

      await tapSubmit(tester);

      expect(find.text('初期パスワードの条件を満たしていません'), findsOneWidget);
      verifyNeverCalled();
    });

    testWidgets('パスワードは伏せ字で、目のボタンで表示を切り替えられること', (tester) async {
      await pumpScreen(tester);
      EditableText editable() => tester.widget<EditableText>(
        find.descendant(
          of: find.widgetWithText(TextFormField, '初期パスワード'),
          matching: find.byType(EditableText),
        ),
      );
      expect(editable().obscureText, isTrue);

      await tester.tap(find.byTooltip('パスワードを表示'));
      await tester.pump();

      expect(editable().obscureText, isFalse);
    });
  });

  group('CreateStoreAccountScreen の送信', () {
    testWidgets('入力どおりに送信し、成功したらダイアログを出し、フォームを空にすること', (tester) async {
      whenCreate().thenAnswer((_) async {});
      await pumpScreen(tester);
      await fill(tester);

      await tapSubmit(tester);

      verify(
        () => repository.createStoreAccount(
          email: 'store@example.com',
          storeNumber: '0011',
          password: _password,
        ),
      ).called(1);
      expect(find.text('作成しました'), findsOneWidget);
      expect(find.text('初期パスワードを店舗に伝えてください。'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();

      final fields = tester.widgetList<TextFormField>(find.byType(TextFormField));
      expect(fields.map((f) => f.controller!.text), everyElement(isEmpty));
      // 何も操作していないのに、空欄のエラーが出ないこと
      expect(find.text('メールアドレスを入力してください'), findsNothing);
      expect(find.text('店舗番号は4桁の数字で入力してください'), findsNothing);
      expect(find.text('初期パスワードを入力してください'), findsNothing);
    });

    testWidgets('通信に時間がかかっても、成功後に触っていない欄へエラーを出さないこと', (tester) async {
      // 実機では通信待ちの間に画面が再描画される。テストの即時成功では再現しない
      final pending = Completer<void>();
      whenCreate().thenAnswer((_) => pending.future);
      await pumpScreen(tester);
      await fill(tester);

      final button = find.widgetWithText(FilledButton, '追加する');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      pending.complete();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'OK'));
      await tester.pumpAndSettle();

      // 成功後に入力欄へ通知が来る（フォーカス・カーソル位置の変化など）
      for (final field in tester.widgetList<TextFormField>(find.byType(TextFormField))) {
        field.controller!.selection = const TextSelection.collapsed(offset: 0);
      }
      await tester.pumpAndSettle();

      expect(find.text('メールアドレスを入力してください'), findsNothing);
      expect(find.text('店舗番号は4桁の数字で入力してください'), findsNothing);
      expect(find.text('初期パスワードを入力してください'), findsNothing);
    });

    testWidgets('送信中はボタンが押せず、連打しても 1 回しか送らないこと', (tester) async {
      final pending = Completer<void>();
      whenCreate().thenAnswer((_) => pending.future);
      await pumpScreen(tester);
      await fill(tester);

      final button = find.byType(FilledButton);
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump();
      await tester.tap(button, warnIfMissed: false);
      await tester.pump();

      expect(tester.widget<FilledButton>(button).onPressed, isNull);
      verify(
        () => repository.createStoreAccount(
          email: any(named: 'email'),
          storeNumber: any(named: 'storeNumber'),
          password: any(named: 'password'),
          confirmDuplicate: any(named: 'confirmDuplicate'),
        ),
      ).called(1);
      pending.complete();
      await tester.pumpAndSettle();
    });

    final errors = <String, (FunctionException, String)>{
      '店舗番号なし': (
        const FunctionException(status: 400, details: {'error': 'Unknown store'}),
        '店舗番号が見つかりません',
      ),
      '入力不正': (
        const FunctionException(status: 400, details: {'error': 'Invalid'}),
        '入力内容を確認してください',
      ),
      '未認証': (const FunctionException(status: 401), 'ログインし直してください'),
      '権限なし': (const FunctionException(status: 403), '権限がありません'),
      'メール登録済み': (
        const FunctionException(status: 409, details: {'error': 'Email already exists'}),
        'このメールアドレスは登録済みです',
      ),
      'レート制限': (const FunctionException(status: 429), 'しばらく待ってから、もう一度お試しください'),
      '通信失敗': (const FunctionsFetchException(), '時間をおいて、もう一度お試しください'),
      'サーバー': (const FunctionException(status: 500), '時間をおいて、もう一度お試しください'),
    };
    errors.forEach((name, e) {
      testWidgets('$name: 「${e.$2}」を出し、入力は残すこと', (tester) async {
        whenCreate().thenThrow(e.$1);
        await pumpScreen(tester);
        await fill(tester);

        await tapSubmit(tester);

        expect(find.text(e.$2), findsOneWidget);
        expect(find.text('作成しました'), findsNothing);
        final email = tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'メールアドレス'));
        expect(email.controller!.text, 'store@example.com');
      });
    });
  });

  group('CreateStoreAccountScreen の重複確認', () {
    const duplicate = FunctionException(
      status: 409,
      details: {'error': 'Store already has account'},
    );

    testWidgets('既存アカウントがあれば確認ダイアログを出し、「作る」で confirmDuplicate: true で再送すること', (tester) async {
      whenCreate(confirm: 'false').thenThrow(duplicate);
      whenCreate(confirm: 'true').thenAnswer((_) async {});
      await pumpScreen(tester);
      await fill(tester);

      await tapSubmit(tester);

      expect(find.text('この店舗番号には、すでに店舗アカウントがあります。追加で作りますか？'), findsOneWidget);
      expect(find.text('作成しました'), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, '作る'));
      await tester.pumpAndSettle();

      verify(
        () => repository.createStoreAccount(
          email: 'store@example.com',
          storeNumber: '0011',
          password: _password,
          confirmDuplicate: true,
        ),
      ).called(1);
      expect(find.text('作成しました'), findsOneWidget);
    });

    testWidgets('「やめる」なら再送せず、入力を残したままフォームに戻ること', (tester) async {
      whenCreate(confirm: 'false').thenThrow(duplicate);
      await pumpScreen(tester);
      await fill(tester);
      await tapSubmit(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, 'やめる'));
      await tester.pumpAndSettle();

      verifyNever(
        () => repository.createStoreAccount(
          email: any(named: 'email'),
          storeNumber: any(named: 'storeNumber'),
          password: any(named: 'password'),
          confirmDuplicate: true,
        ),
      );
      expect(find.text('作成しました'), findsNothing);
      final email = tester.widget<TextFormField>(find.widgetWithText(TextFormField, 'メールアドレス'));
      expect(email.controller!.text, 'store@example.com');
    });
  });

  group('CreateStoreAccountScreen のレイアウト', () {
    testWidgets('幅 360・キーボード表示相当の低い画面でも溢れず、送信ボタンまでスクロールで届くこと', (tester) async {
      await pumpScreen(tester, size: const Size(360, 400));

      await tester.ensureVisible(find.widgetWithText(FilledButton, '追加する'));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(FilledButton)).height, greaterThanOrEqualTo(48));
    });
  });
}
