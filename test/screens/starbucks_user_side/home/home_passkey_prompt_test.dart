import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/connectivity_check_provider.dart';
import 'package:testingapp/provider/passkey_state_provider.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/home/main.dart';
import 'package:testingapp/services/passkey_prompt_policy.dart';

import '../../../helpers/tier1_screen.dart';

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

class _MockPasskeyPromptPolicy extends Mock implements PasskeyPromptPolicy {}

class _FakePasskeyNotifier extends PasskeyNotifier {
  @override
  PasskeyState build() => const PasskeyState(isAvailable: true, hasCheckedAvailability: true);
}

/// ホーム画面のパスキー登録提案は「ログインの成功」だけを起点にすること。
///
/// 期待する挙動: ログイン画面からのログイン成功（`signedIn`）で提案の判定に入る。
/// 保存済みセッションでの起動（`initialSession`）やトークン更新では判定に入らない。
///
/// 提案の可否判定は `PasskeyPromptPolicy.tryStartPrompt` が最初に呼ばれる箇所なので、
/// これをフェイクにして「判定に入った回数」で確かめる（ダイアログ自体の表示は
/// `showAppConfirmDialog` の責務であり、ここでは起点だけを見る）。
void main() {
  late StreamController<AuthState> authEvents;
  late _MockPasskeyPromptPolicy policy;

  Session fakeSession() => Session(
    accessToken: 'token',
    tokenType: 'bearer',
    user: const User(
      id: 'user-1',
      appMetadata: <String, dynamic>{},
      userMetadata: <String, dynamic>{},
      aud: 'authenticated',
      createdAt: '2026-01-01T00:00:00Z',
    ),
  );

  setUp(() {
    authEvents = StreamController<AuthState>.broadcast();
    addTearDown(authEvents.close);

    policy = _MockPasskeyPromptPolicy();
    // 判定に入った回数だけを数える。false を返すのでダイアログ以降には進まない
    when(() => policy.tryStartPrompt()).thenAnswer((_) async => false);
  });

  Future<void> pumpHome(WidgetTester tester) async {
    final goTrue = _MockGoTrueClient();
    when(() => goTrue.onAuthStateChange).thenAnswer((_) => authEvents.stream);
    final supabase = _MockSupabaseClient();
    when(() => supabase.auth).thenReturn(goTrue);

    final overrides = <Override>[
      supabaseClientProvider.overrideWithValue(supabase),
      passkeyPromptPolicyProvider.overrideWithValue(policy),
      passkeyStateProvider.overrideWith(_FakePasskeyNotifier.new),
      connectivityCheckProvider.overrideWith(
        (ref) =>
            Stream<List<ConnectivityResult>>.value(<ConnectivityResult>[ConnectivityResult.wifi]),
      ),
      initialAuthStateProvider.overrideWith((ref) async => fakeSession().user),
      authStateProvider.overrideWith((ref) => Stream<User?>.value(fakeSession().user)),
    ];
    // テスト環境のフォント（Ahem）は実機より幅が広く、既定の 390px 幅では
    // モバイルオーダーのカードが溢れて落ちる。提案の起点とは無関係なので、広い画面で描画する
    await pumpScreen(tester, const Home(), overrides: overrides, size: const Size(800, 1600));
    await tester.pump();
  }

  void emit(AuthChangeEvent event) {
    authEvents.add(AuthState(event, fakeSession()));
  }

  testWidgets('保存済みセッションでの起動（initialSession）では提案の判定に入らないこと', (tester) async {
    await pumpHome(tester);

    emit(AuthChangeEvent.initialSession);
    await tester.pump();
    await tester.pump();

    verifyNever(() => policy.tryStartPrompt());
  });

  testWidgets('トークン更新・ユーザー情報更新では提案の判定に入らないこと', (tester) async {
    await pumpHome(tester);

    emit(AuthChangeEvent.tokenRefreshed);
    emit(AuthChangeEvent.userUpdated);
    await tester.pump();
    await tester.pump();

    verifyNever(() => policy.tryStartPrompt());
  });

  testWidgets('ログインが成功（signedIn）したときに提案の判定に入ること', (tester) async {
    await pumpHome(tester);

    emit(AuthChangeEvent.signedIn);
    await tester.pump();
    await tester.pump();

    verify(() => policy.tryStartPrompt()).called(1);
  });
}
