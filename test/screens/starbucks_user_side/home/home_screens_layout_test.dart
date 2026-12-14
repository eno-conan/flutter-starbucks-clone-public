import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/app/launcher.dart';
import 'package:testingapp/provider/auth_state_provider.dart';
import 'package:testingapp/provider/connectivity_check_provider.dart';
import 'package:testingapp/provider/passkey_state_provider.dart';
import 'package:testingapp/provider/supabase_client_provider.dart';
import 'package:testingapp/screens/starbucks_user_side/home/main.dart';
import 'package:testingapp/shared/widgets/error_screen.dart';
import 'package:testingapp/shared/widgets/splash_screen.dart';
import 'package:testingapp/shared/widgets/under_development_screen.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

// ホーム・ランチャー・起動画面・エラー画面・開発中の画面のはみ出しを確かめる（#1400）。

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

class _FakePasskeyNotifier extends PasskeyNotifier {
  @override
  PasskeyState build() => const PasskeyState(isAvailable: true, hasCheckedAvailability: true);
}

void main() {
  testLayoutMatrix('ホーム画面（ログイン済み）', (tester, size) async {
    final goTrue = _MockGoTrueClient();
    when(() => goTrue.onAuthStateChange).thenAnswer((_) => const Stream<AuthState>.empty());
    final supabase = _MockSupabaseClient();
    when(() => supabase.auth).thenReturn(goTrue);
    const user = User(
      id: 'user-1',
      appMetadata: <String, dynamic>{},
      userMetadata: <String, dynamic>{},
      aud: 'authenticated',
      createdAt: '2026-01-01T00:00:00Z',
    );

    await pumpScreen(
      tester,
      const Home(),
      size: size,
      overrides: <Override>[
        supabaseClientProvider.overrideWithValue(supabase),
        passkeyStateProvider.overrideWith(_FakePasskeyNotifier.new),
        connectivityCheckProvider.overrideWith(
          (ref) =>
              Stream<List<ConnectivityResult>>.value(<ConnectivityResult>[ConnectivityResult.wifi]),
        ),
        initialAuthStateProvider.overrideWith((ref) async => user),
        authStateProvider.overrideWith((ref) => Stream<User?>.value(user)),
      ],
    );
    await tester.pump();

    // 読み込み中やオフライン表示のまま素通りしていないこと
    expect(find.byKey(const ValueKey('top_page_sliver_app_bar')), findsOneWidget);
  });

  testLayoutMatrix('ランチャー画面（全項目）', (tester, size) async {
    await pumpScreen(tester, const LauncherScreen(), size: size);
    await tester.pump();
  });

  testLayoutMatrix('起動画面', (tester, size) async {
    await pumpScreen(tester, const SplashScreen(), size: size);
  });

  testLayoutMatrix('エラー画面（ホームへ戻るボタンつき）', (tester, size) async {
    await pumpScreen(
      tester,
      ErrorScreen(error: 'ネットワークに接続できません。しばらくしてからもう一度お試しください。', onBackToHome: () {}),
      size: size,
    );
  });

  testLayoutMatrix('開発中の画面', (tester, size) async {
    await pumpScreen(tester, const UnderDevelopment(featureName: 'モバイルオーダーの履歴'), size: size);
  });
}
