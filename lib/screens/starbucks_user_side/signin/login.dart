import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../constants/design_tokens.g.dart';
import '../../../constants/my_colors.dart';
import '../../../constants/route_paths.dart';
import '../../../core/services/logger_service.dart';
import '../../../provider/passkey_state_provider.dart';
import '../../../provider/service_providers.dart';
import '../../../provider/store_admin_provider.dart';
import '../../../provider/supabase_client_provider.dart';
import '../../../services/auth_service.dart';
import '../../../services/passkey_auth_service.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import '../../starbucks_store_side/setting/admin_mfa.dart';
import '../home/main.dart';
import 'widgets/email_password_login_form.dart';
import 'widgets/google_login_button.dart';
import 'widgets/passkey_login_button.dart';

/// ログイン画面
///
/// 認証手段はパスキー / Google / メールアドレス・パスワードの3つ。この順に上から並べる。
/// パスキーは「登録済みユーザーの追加の認証手段」であり、
/// 未対応端末や未登録ユーザーには従来の導線がそのまま残る。
/// 指紋・顔認証は独立した手段ではなく、パスキーを使うときに OS が出す解錠の画面。
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({
    super.key,
    this.redirectTo,
    this.showGoogleLogin = true,
    this.title = defaultTitle,
  });
  static String routeName = RoutePaths.login;

  /// 画面のタイトルの既定（会員側）。
  static const String defaultTitle = '会員ログイン';

  /// 店舗側から来たときのタイトル。
  static const String storeSideTitle = '店舗ログイン';

  /// クエリパラメータ名。ログイン後の遷移先（アプリ内のパス）を渡す。
  static const String redirectQueryKey = 'redirect';

  /// ログイン後の遷移先。null のときはホーム。
  ///
  /// 店舗側の端末は、固定のアカウントを持たず、この画面でログインして店舗側の画面へ戻る。
  /// Google 認証は外部ブラウザ経由でこの画面に戻らないため、この遷移先は使われない。
  final String? redirectTo;

  /// Google ログインのボタンを出すか。
  ///
  /// 店舗側のログインでは出さない。Google で入ると、店舗のアカウントとは別のアカウントが
  /// 作られるだけで、`store_profiles` に紐づかず、店舗側を使えないため。
  final bool showGoogleLogin;

  /// 画面のタイトル。店舗側から来たときは「店舗ログイン」（会員側と同じ画面を使うため、区別を出す）。
  final String title;

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  late final SupabaseClient _supabase;
  late final AuthService _authService;

  String? _email;
  bool _isLoading = false;
  StreamSubscription<AuthState>? _authStateSubscription;

  @override
  void initState() {
    super.initState();
    _supabase = ref.read(supabaseClientProvider);
    _authService = ref.read(authServiceProvider);
    _setupAuthStateListener();

    // ref を使う処理はビルド完了後に実行する（initState 中は InheritedWidget を参照できない）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(passkeyStateProvider.notifier).checkAvailability();
    });
  }

  @override
  void dispose() {
    _authStateSubscription?.cancel();
    super.dispose();
  }

  void _setupAuthStateListener() {
    // FCMトークンのリフレッシュ購読は FcmTokenSyncService に移管済み。
    // ここで購読すると認証イベントのたびにリスナーが増えるため行わない。
    _authStateSubscription = _supabase.auth.onAuthStateChange.listen((data) {
      _handleAuthStateChange(data.event, data.session);
    });
  }

  Future<void> _handleAuthStateChange(AuthChangeEvent event, Session? session) async {
    String? newEmail;
    const bool newIsLoading = false;

    switch (event) {
      case AuthChangeEvent.initialSession:
        if (kDebugMode) {
          LoggerService.info('login:AuthChangeEvent.initialSession');
        }
        newEmail = session?.user.email;
      case AuthChangeEvent.signedIn:
        newEmail = session?.user.email;
      case AuthChangeEvent.signedOut:
        newEmail = null;
      case AuthChangeEvent.passwordRecovery:
      case AuthChangeEvent.tokenRefreshed:
        newEmail = session?.user.email;
      case AuthChangeEvent.userUpdated:
        newEmail = null;
      case AuthChangeEvent.userDeleted:
      case AuthChangeEvent.mfaChallengeVerified:
        return; // No state change needed
    }

    // 状態が変わった場合のみ setState を実行
    if (_email != newEmail || _isLoading != newIsLoading) {
      if (mounted) {
        setState(() {
          _email = newEmail;
          _isLoading = newIsLoading;
        });
      }
    }
  }

  void setLoading(bool loading) {
    if (_isLoading != loading) {
      setState(() {
        _isLoading = loading;
      });
    }
  }

  Future<void> _navigateToHome() async {
    if (mounted) {
      // 通知許可リクエストとFCMトークン登録は、signedIn イベントを受けて
      // FcmTokenSyncService（app.dart で起動）が行う
      final destination = widget.redirectTo ?? Home.routeName;
      // 管理者（店舗アカウントを作れる）は、パスワード・パスキーのあとに認証アプリでの確認（aal2）へ進む。
      // 画面で促すだけで、本当の防御は Edge Function 側の aal2 確認
      final user = ref.read(supabaseClientProvider).auth.currentUser;
      if (isStoreAdminUser(user)) {
        context.go(
          Uri(
            path: AdminMfaScreen.routeName,
            queryParameters: {AdminMfaScreen.redirectQueryKey: destination},
          ).toString(),
        );
        return;
      }
      context.go(destination);
    }
  }

  /// パスキーでログインする
  ///
  /// 画面表示と同時の自動起動はしない。OS のパスキー UI はモーダルで、
  /// 意図せず出るとキャンセル操作を強いるため、必ずユーザー操作を起点にする。
  Future<void> _signInWithPasskey() async {
    setLoading(true);
    try {
      await ref.read(passkeyAuthServiceProvider).signIn();
      if (!mounted) {
        return;
      }
      setLoading(false);
      await _navigateToHome();
    } on PasskeyException catch (error) {
      if (!mounted) {
        return;
      }
      setLoading(false);
      // ユーザーがキャンセルした場合は何も表示せず静かに戻す
      if (!error.isCancelled) {
        _showSnackBar(error.userMessage);
      }
    } catch (error) {
      // 想定外の例外でローディングが固まらないようにする
      LoggerService.warn('パスキーログインで想定外のエラーが発生しました', error);
      if (!mounted) {
        return;
      }
      setLoading(false);
      _showSnackBar('パスキーでのログインに失敗しました');
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 3)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 本文はスクロール可能なので、キーボード表示時は本文の高さを縮めてよい（OverPixel にならない）
      appBar: AppBar(
        scrolledUnderElevation: 0, //背景色が灰色になるのを防ぐオプション
        backgroundColor: _isLoading ? Colors.black38 : DesignTokens.colorSemanticBackgroundSurface,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new),
          onPressed: () => context.pop(),
        ),
      ),
      body: Stack(
        children: [
          _buildAuthenticationBody(),
          _Header(title: widget.title),
          if (_isLoading)
            const Positioned.fill(
              child: ColoredBox(
                color: Colors.black38,
                child: Center(
                  child: CircularProgressIndicator(color: MyColors.circularProgressIndicatorColor),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 認証手段を「安全で手軽な順」に並べる（設計書 0002）
  ///
  /// パスキー（使える端末のみ）→ Google → メールアドレス・パスワードの順。
  /// どの手段でも、成功後の FCM トークン登録は FcmTokenSyncService が
  /// `onAuthStateChange` を起点に行うため、ここでは何も呼ばない。
  Widget _buildAuthenticationBody() {
    final isPasskeyAvailable = ref.watch(passkeyStateProvider).canUsePasskey;

    // メールアドレス・パスワードを最下部に置くと、キーボードが入力欄を隠しうる。
    // スクロール可能にして、キーボード表示時は入力欄が見える位置までスクロールさせる。
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 15),
      child: Column(
        children: [
          const SizedBox(height: 100),
          // パスキーログインボタン（この端末でパスキーが使える場合のみ表示）
          if (isPasskeyAvailable) ...[
            PasskeyLoginButton(onPressed: _isLoading ? null : _signInWithPasskey),
            const SizedBox(height: 15),
            const Divider(color: MyColors.settingDivider, thickness: 2),
            const SizedBox(height: 15),
          ],
          // 分割したGoogleログインウィジェット（店舗側のログインでは出さない）
          // パスキー登録の提案はログイン手段によらずホーム画面で行う
          // （lib/shared/widgets/dialogs/passkey_registration_prompt.dart）。
          // Google認証は外部ブラウザへ遷移しコールバックを app.dart が処理するため、
          // この画面には戻ってこない。
          if (widget.showGoogleLogin) ...[
            GoogleLoginButton(
              authService: _authService,
              isLoading: _isLoading,
              email: _email,
              onLoginSuccess: _navigateToHome,
              onLoadingStateChanged: setLoading,
              showSnackBar: _showSnackBar,
            ),
            const SizedBox(height: 15),
            const Divider(color: MyColors.settingDivider, thickness: 2),
            const SizedBox(height: 15),
          ],
          // 分割したEmailログインウィジェット
          EmailPasswordLoginForm(
            authService: _authService,
            onLoginSuccess: _navigateToHome,
            onLoadingStateChanged: setLoading,
            showSnackBar: _showSnackBar,
          ),
          const SizedBox(height: 15),
        ],
      ),
    );
  }
}

/// ヘッダー
class _Header extends StatelessWidget {
  const _Header({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    // 少し浮かせる
    return Material(
      elevation: 1.0,
      child: Container(
        width: double.infinity,
        color: DesignTokens.colorSemanticBackgroundSurface,
        padding: const EdgeInsets.only(left: 15, right: 15, bottom: 10),
        child: MyCustomText(text: title, fontSize: 28),
      ),
    );
  }
}
