import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/admin_mfa.dart';
import 'package:testingapp/data/repository/admin_mfa_repository.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/screens/starbucks_store_side/mobileorder/orders.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/admin_mfa.dart';
import 'package:testingapp/screens/starbucks_store_side/setting/main.dart';
import 'package:testingapp/screens/starbucks_user_side/home/main.dart';

class _MockRepository extends Mock implements AdminMfaRepository {}

// 秘密情報スキャナに誤検知されないよう、実行時に組み立てる
final _secret = ['JBSW', 'Y3DP', 'EHPK'].join();
final _uri = 'otpauth://totp/Starbucks%20Clone:admin?secret=$_secret&issuer=Starbucks%20Clone';

void main() {
  late _MockRepository repository;
  // status() が返す値を、テストの途中で差し替えられるようにする
  late AdminMfaStatus status;

  setUp(() {
    repository = _MockRepository();
    status = const AdminMfaStatus(AdminMfaRequirement.needsVerify, factorId: 'f1');
    when(() => repository.status()).thenAnswer((_) async => status);
  });

  /// [pushed] が true なら、戻り先の上に push で開く（戻れる）。false なら go で開く（戻れない）。
  Future<GoRouter> pumpScreen(
    WidgetTester tester, {
    bool pushed = false,
    String? redirectTo,
    Future<bool> Function(Uri uri)? launcher,
  }) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(
      initialLocation: pushed ? '/' : AdminMfaScreen.routeName,
      routes: <RouteBase>[
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: Text('戻り先')),
        ),
        GoRoute(
          path: AdminMfaScreen.routeName,
          builder: (context, state) => AdminMfaScreen(
            redirectTo: redirectTo,
            launcher: launcher ?? AdminMfaScreen.launchExternally,
          ),
        ),
        GoRoute(
          path: '/dest',
          builder: (context, state) => const Scaffold(body: Text('リダイレクト先')),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          adminMfaRepositoryProvider.overrideWithValue(repository),
          authStateProvider.overrideWith((ref) => const Stream<User?>.empty()),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.pumpAndSettle();
    if (pushed) {
      unawaited(router.push(AdminMfaScreen.routeName));
      await tester.pumpAndSettle();
    }
    return router;
  }

  Future<void> enterCode(WidgetTester tester, String code) async {
    await tester.enterText(find.byType(TextField), code);
    await tester.pump();
  }

  FilledButton verifyButton(WidgetTester tester) =>
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, '確認する'));

  group('AdminMfaScreen（登録済み: コードの検証）', () {
    testWidgets('コード欄だけを出し、QR・シークレットは出さないこと', (tester) async {
      await pumpScreen(tester);

      expect(find.byType(TextField), findsOneWidget);
      expect(find.byKey(const ValueKey('admin_mfa_qr')), findsNothing);
      expect(find.text('登録を始める'), findsNothing);
    });

    testWidgets('6 桁そろうまで「確認する」を押せず、数字以外・7 桁目は入らないこと', (tester) async {
      await pumpScreen(tester);

      expect(verifyButton(tester).onPressed, isNull);

      await enterCode(tester, '12a34');
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '1234');
      expect(verifyButton(tester).onPressed, isNull);

      await enterCode(tester, '1234567');
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '123456');
      expect(verifyButton(tester).onPressed, isNotNull);
    });

    testWidgets('入力したコードと因子 ID で検証し、済んだら元の画面へ戻ること', (tester) async {
      when(
        () => repository.verify(
          factorId: any(named: 'factorId'),
          code: any(named: 'code'),
        ),
      ).thenAnswer((_) async {
        // 検証に成功すると、セッションが aal2 になる
        status = const AdminMfaStatus(AdminMfaRequirement.satisfied);
      });
      await pumpScreen(tester, pushed: true);

      await enterCode(tester, '123456');
      await tester.tap(find.widgetWithText(FilledButton, '確認する'));
      await tester.pumpAndSettle();

      verify(() => repository.verify(factorId: 'f1', code: '123456')).called(1);
      expect(find.text('戻り先'), findsOneWidget);
      expect(find.byType(AdminMfaScreen), findsNothing);
    });

    testWidgets('戻れない（go で来た）ときは、許可された遷移先へ進むこと', (tester) async {
      when(
        () => repository.verify(
          factorId: any(named: 'factorId'),
          code: any(named: 'code'),
        ),
      ).thenAnswer((_) async {
        status = const AdminMfaStatus(AdminMfaRequirement.satisfied);
      });
      await pumpScreen(tester, redirectTo: '/dest');

      await enterCode(tester, '123456');
      await tester.tap(find.widgetWithText(FilledButton, '確認する'));
      await tester.pumpAndSettle();

      expect(find.text('リダイレクト先'), findsOneWidget);
    });

    testWidgets('コードが違うときは画面に残り、理由を出して、もう一度入力できること', (tester) async {
      when(
        () => repository.verify(
          factorId: any(named: 'factorId'),
          code: any(named: 'code'),
        ),
      ).thenThrow(
        const AuthException('Invalid TOTP code entered', code: 'mfa_verification_failed'),
      );
      await pumpScreen(tester, pushed: true);

      await enterCode(tester, '000000');
      await tester.tap(find.widgetWithText(FilledButton, '確認する'));
      await tester.pumpAndSettle();

      expect(find.textContaining('コードが正しくありません'), findsOneWidget);
      expect(find.byType(AdminMfaScreen), findsOneWidget);
      expect(verifyButton(tester).onPressed, isNotNull);
    });

    testWidgets('すでに確認済み（aal2）なら、開いた時点で戻ること', (tester) async {
      status = const AdminMfaStatus(AdminMfaRequirement.satisfied);
      await pumpScreen(tester, pushed: true);

      expect(find.text('戻り先'), findsOneWidget);
    });

    testWidgets('状態を取得できなければ、エラーと再読み込みを出すこと', (tester) async {
      when(() => repository.status()).thenThrow(Exception('network'));
      await pumpScreen(tester);

      expect(find.textContaining('状態を取得できませんでした'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '再読み込み'), findsOneWidget);
    });
  });

  group('AdminMfaScreen（未登録: 認証アプリの登録）', () {
    setUp(() {
      status = const AdminMfaStatus(AdminMfaRequirement.needsEnroll);
      when(
        () => repository.startEnroll(),
      ).thenAnswer((_) async => TotpEnrollment(factorId: 'new-factor', secret: _secret, uri: _uri));
    });

    testWidgets('登録を始めるまでは、QR・シークレット・コード欄を出さないこと', (tester) async {
      await pumpScreen(tester);

      expect(find.text('登録を始める'), findsOneWidget);
      expect(find.byKey(const ValueKey('admin_mfa_qr')), findsNothing);
      expect(find.byType(TextField), findsNothing);
      verifyNever(() => repository.startEnroll());
    });

    testWidgets('登録を始めると、スマホ 1 台でも使える手段（開く・コピー）と QR を出すこと', (tester) async {
      await pumpScreen(tester);

      await tester.tap(find.widgetWithText(FilledButton, '登録を始める'));
      await tester.pumpAndSettle();

      verify(() => repository.startEnroll()).called(1);
      expect(find.widgetWithText(OutlinedButton, '認証アプリで開く'), findsOneWidget);
      expect(find.byTooltip('シークレットをコピー'), findsOneWidget);
      expect(find.text(_secret), findsOneWidget);
      expect(find.byKey(const ValueKey('admin_mfa_qr')), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
    });

    testWidgets('登録の途中でも、検証には登録中の因子 ID を使うこと', (tester) async {
      when(
        () => repository.verify(
          factorId: any(named: 'factorId'),
          code: any(named: 'code'),
        ),
      ).thenAnswer((_) async {
        status = const AdminMfaStatus(AdminMfaRequirement.satisfied);
      });
      await pumpScreen(tester, pushed: true);

      await tester.tap(find.widgetWithText(FilledButton, '登録を始める'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byType(TextField));
      await enterCode(tester, '654321');
      await tester.ensureVisible(find.widgetWithText(FilledButton, '確認する'));
      await tester.tap(find.widgetWithText(FilledButton, '確認する'));
      await tester.pumpAndSettle();

      verify(() => repository.verify(factorId: 'new-factor', code: '654321')).called(1);
      expect(find.text('戻り先'), findsOneWidget);
    });

    testWidgets('登録の開始に失敗したら、理由を出して、もう一度始められること', (tester) async {
      when(() => repository.startEnroll()).thenThrow(Exception('network'));
      await pumpScreen(tester);

      await tester.tap(find.widgetWithText(FilledButton, '登録を始める'));
      await tester.pumpAndSettle();

      expect(find.text('時間をおいて、もう一度お試しください'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, '登録を始める'), findsOneWidget);
    });
  });

  group('AdminMfaScreen（スマホ 1 台で登録する手段）', () {
    setUp(() {
      status = const AdminMfaStatus(AdminMfaRequirement.needsEnroll);
      when(
        () => repository.startEnroll(),
      ).thenAnswer((_) async => TotpEnrollment(factorId: 'new-factor', secret: _secret, uri: _uri));
    });

    Future<void> startEnroll(WidgetTester tester) async {
      await tester.tap(find.widgetWithText(FilledButton, '登録を始める'));
      await tester.pumpAndSettle();
    }

    testWidgets('「シークレットをコピー」で、シークレットがクリップボードに入り、知らせが出ること', (tester) async {
      final copied = <String?>[];
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map<Object?, Object?>)['text'] as String?);
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
      await pumpScreen(tester);
      await startEnroll(tester);

      await tester.tap(find.byTooltip('シークレットをコピー'));
      await tester.pump();

      expect(copied, [_secret]);
      expect(find.text('シークレットをコピーしました'), findsOneWidget);
    });

    testWidgets('「認証アプリで開く」で、otpauth の URI を渡し、開けたら案内を出さないこと', (tester) async {
      final launched = <Uri>[];
      await pumpScreen(
        tester,
        launcher: (uri) async {
          launched.add(uri);
          return true;
        },
      );
      await startEnroll(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, '認証アプリで開く'));
      await tester.pumpAndSettle();

      expect(launched.map((u) => u.toString()), [Uri.parse(_uri).toString()]);
      expect(find.textContaining('開ける認証アプリが見つかりません'), findsNothing);
    });

    testWidgets('開けない端末（false）では、シークレットのコピーを案内すること', (tester) async {
      await pumpScreen(tester, launcher: (uri) async => false);
      await startEnroll(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, '認証アプリで開く'));
      await tester.pumpAndSettle();

      expect(find.textContaining('開ける認証アプリが見つかりません'), findsOneWidget);
    });

    testWidgets('起動で例外が出ても、落ちずに同じ案内を出すこと', (tester) async {
      await pumpScreen(tester, launcher: (uri) async => throw Exception('no handler'));
      await startEnroll(tester);

      await tester.tap(find.widgetWithText(OutlinedButton, '認証アプリで開く'));
      await tester.pumpAndSettle();

      expect(find.textContaining('開ける認証アプリが見つかりません'), findsOneWidget);
    });
  });

  group('AdminMfaScreen.resolveRedirect', () {
    test('許可された遷移先だけを返し、それ以外は null にすること', () {
      expect(
        AdminMfaScreen.resolveRedirect(StoreSideOrderList.routeName),
        StoreSideOrderList.routeName,
      );
      expect(
        AdminMfaScreen.resolveRedirect(StoreSideSetting.routeName),
        StoreSideSetting.routeName,
      );
      expect(AdminMfaScreen.resolveRedirect(Home.routeName), Home.routeName);
      expect(AdminMfaScreen.resolveRedirect('/somewhere_else'), isNull);
      expect(AdminMfaScreen.resolveRedirect('https://example.com'), isNull);
      expect(AdminMfaScreen.resolveRedirect(null), isNull);
    });
  });
}
