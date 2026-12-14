import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/app_router.dart';
import '../config/deep_link_paths.dart';
import '../constants/design_tokens.g.dart';
import '../constants/id_keys.dart';
import '../constants/my_colors.dart';
import '../core/services/logger_service.dart';
import '../provider/responsive_dimensions_provider.dart';
import '../provider/service_providers.dart';
import '../provider/supabase_client_provider.dart';
import '../screens/starbucks_user_side/home/main.dart';
import '../services/crashlytics_user_sync_service.dart';
import '../services/fcm_token_sync_service.dart';
import '../shared/widgets/app_text_scale_limit.dart';
import '../shared/widgets/error_screen.dart';
import '../shared/widgets/splash_screen.dart';
import 'launcher.dart';

/// アプリ共通テーマ（#1003）
///
/// 画面ごとに個別指定しなくても、Flutter 既定の紫に落ちないようにするための土台。
/// 値は `design/tokens.json` を正とし、生成された `DesignTokens` を参照する。
/// tokens.json に対応する値がまだ無いもの（エラー色・入力欄の通常時の枠線）は `MyColors` を使う。
/// 各画面で `focusedBorder` などを個別指定している場合は、そちらが優先される。
ThemeData _buildAppTheme() {
  final colorScheme = ColorScheme.fromSeed(seedColor: DesignTokens.colorSemanticActionPrimary)
      .copyWith(
        primary: DesignTokens.colorSemanticActionPrimary,
        onPrimary: DesignTokens.colorSemanticActionOnPrimary,
        error: MyColors.errorMessageText,
      );

  return ThemeData(
    fontFamily: 'NotoSansJP',
    colorScheme: colorScheme,
    appBarTheme: const AppBarTheme(),
    // 入力欄：未指定の TextField でも枠線・フォーカス色・カーソルがグリーンになる
    inputDecorationTheme: const InputDecorationTheme(
      enabledBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: MyColors.textFieldborderSide),
      ),
      focusedBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: DesignTokens.colorSemanticActionPrimary),
      ),
      errorBorder: UnderlineInputBorder(borderSide: BorderSide(color: MyColors.errorMessageText)),
      focusedErrorBorder: UnderlineInputBorder(
        borderSide: BorderSide(color: MyColors.errorMessageText),
      ),
    ),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: DesignTokens.colorSemanticActionPrimary,
      selectionHandleColor: DesignTokens.colorSemanticActionPrimary,
    ),
    // ダイアログ：素の AlertDialog でも共通ダイアログと近い見た目にする
    dialogTheme: const DialogThemeData(
      backgroundColor: DesignTokens.colorSemanticBackgroundSurface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(DesignTokens.radiusCard)),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: DesignTokens.colorSemanticActionPrimary,
        foregroundColor: DesignTokens.colorSemanticActionOnPrimary,
      ),
    ),
  );
}

/// アプリケーションのエントリーポイント
class TestingApp extends ConsumerStatefulWidget {
  const TestingApp({super.key});

  @override
  ConsumerState<TestingApp> createState() => _TestingAppState();
}

class _TestingAppState extends ConsumerState<TestingApp> {
  late AppLinks _appLinks;
  StreamSubscription<Uri>? _linkSubscription;
  bool _isProcessingDeepLink = false;
  bool _isInitializing = true; // ←追加: 初期化中フラグ
  late final _authService = ref.read(authServiceProvider);
  late final FcmTokenSyncService _fcmTokenSyncService;
  late final CrashlyticsUserSyncService _crashlyticsUserSyncService;

  final _router = GoRouter(
    initialLocation: SplashScreen.routeName,
    routes: AppRouter.routes,
    redirect: (context, state) {
      // リダイレクト処理の詳細ログを追加
      if (kDebugMode) {
        debugPrint('GoRouter redirect - location: ${state.uri}, path: ${state.uri.path}');
      }
      return null;
    },
    // 未知のパスに遷移しようとした場合の処理
    //
    // 以前はランチャー画面を黙って表示していたため、ルート定義のミスが
    // 「タップしても何も起きないように見える」形で隠れてしまっていた。
    // エラー画面を出したうえでホームへ戻れるようにし、ログにも残す。
    errorBuilder: (context, state) {
      LoggerService.warn('遷移先のルートが見つかりません: ${state.uri.path}');
      return ErrorScreen(
        error: '画面を表示できませんでした',
        onBackToHome: () => context.go(LauncherPage.routeName),
      );
    },
  );

  @override
  void initState() {
    super.initState();
    _fcmTokenSyncService = ref.read(fcmTokenSyncServiceProvider);
    // 認証状態を起点にFCMトークンを登録する（認証手段を問わず自動で走る）
    _fcmTokenSyncService.start();
    // 認証状態を起点にCrashlyticsのユーザー識別子（UUID）を設定・消去する
    _crashlyticsUserSyncService = ref.read(crashlyticsUserSyncServiceProvider);
    _crashlyticsUserSyncService.start();
    _initializeApp();
  }

  @override
  void dispose() {
    _linkSubscription?.cancel();
    unawaited(_fcmTokenSyncService.dispose());
    unawaited(_crashlyticsUserSyncService.dispose());
    super.dispose();
  }

  /// アプリの初期化処理
  Future<void> _initializeApp() async {
    // FCMトークン登録は FcmTokenSyncService が onAuthStateChange 起点で行うため、
    // ここでの個別登録は不要（initialSession イベントで自動的に登録される）

    // コールドスタート時のディープリンク処理
    final uri = await _getInitialDeepLink();

    if (uri != null) {
      if (kDebugMode) {
        LoggerService.info('Got initial deep link: $uri');
      }
      openAppLink(uri);
    } else {
      // ディープリンクがない場合はランチャー画面へ
      _router.go(LauncherPage.routeName);
    }

    // アプリ起動後のディープリンク処理を開始
    _listenToDeepLinks();

    // ←追加: 初期化完了
    setState(() {
      _isInitializing = false;
    });
  }

  /// 初期ディープリンクを取得
  Future<Uri?> _getInitialDeepLink() async {
    try {
      _appLinks = AppLinks();
      return await _appLinks.getInitialLink();
    } catch (e) {
      if (kDebugMode) {
        LoggerService.warn('Error getting initial deep link: $e');
      }
      return null;
    }
  }

  /// ディープリンクのストリームをリッスン
  void _listenToDeepLinks() {
    _linkSubscription = _appLinks.uriLinkStream.listen((uri) {
      if (kDebugMode) {
        LoggerService.info('Got deep link while app running: $uri');
      }
      openAppLink(uri);
    });
  }

  void openAppLink(Uri uri) {
    setState(() {
      _isProcessingDeepLink = true;
    });

    if (!_isValidUri(uri)) {
      if (kDebugMode) {
        debugPrint('Invalid URI: $uri');
      }
      _navigateToMenu();
      setState(() {
        _isProcessingDeepLink = false;
      });
      return;
    }

    // OAuth コールバック処理（testingapp://callback または HTTPS /callback）
    if (uri.scheme == 'testingapp' && uri.host == 'callback') {
      _handleOAuthCallback();
      return;
    }

    if (uri.scheme == 'https' && uri.path == '/callback' && _isValidHost(uri.host)) {
      _handleOAuthCallback();
      return;
    }

    final path = uri.path.isEmpty ? '/' : uri.path;
    final deepLinkPath = DeepLinkPath.fromString(path);

    if (deepLinkPath != null) {
      deepLinkPath.handle(uri, _router, _authService);
    } else {
      _navigateToMenu();
    }

    // 遷移完了後、即座にローディングを解除
    setState(() {
      _isProcessingDeepLink = false;
    });
  }

  /// OAuth コールバックを処理してHome画面へ遷移
  ///
  /// URL からのセッション確立（`getSessionFromUrl`）は `supabase_flutter` の
  /// ディープリンクハンドラが行うため、ここでは呼び出さない。
  /// PKCE の flow state は一度しか使えず、二重に呼ぶと後から来たほうが
  /// `flow_state_not_found` で失敗し、未捕捉の非同期エラーとして Crashlytics に残る。
  /// ここでは `onAuthStateChange` の `signedIn` を待つ経路だけに任せる。
  Future<void> _handleOAuthCallback() async {
    final supabase = ref.read(supabaseClientProvider);

    // ディープリンクハンドラの処理が非同期に完了する場合に備え、
    // セッションが未確立であれば onAuthStateChange で signedIn を待機する
    var session = supabase.auth.currentSession;
    if (session == null) {
      try {
        final authData = await supabase.auth.onAuthStateChange
            .where((data) => data.event == AuthChangeEvent.signedIn && data.session != null)
            .first
            .timeout(const Duration(seconds: 5));
        session = authData.session;
      } catch (e) {
        if (kDebugMode) {
          LoggerService.warn('OAuth セッション確立待機エラー: $e');
        }
      }
    }

    if (session != null) {
      // FCMトークン登録は signedIn イベントを受けて FcmTokenSyncService が行う
      _navigateToHome();
    } else {
      if (kDebugMode) {
        LoggerService.warn('OAuth session が存在しません');
      }
    }

    if (mounted) {
      setState(() {
        _isProcessingDeepLink = false;
      });
    }
  }

  /// ランチャー画面に安全に遷移する
  void _navigateToMenu() {
    // 現在のルーティングコンテキストをリセットしてランチャー画面に遷移
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _router.go(LauncherPage.routeName);
    });
  }

  /// Homeページに安全に遷移する（OAuth認証後）
  void _navigateToHome() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _router.go(Home.routeName);
    });
  }

  /// URIの妥当性を検証(スキームとホストの両方をチェック)
  bool _isValidUri(Uri uri) {
    // カスタムスキーム(開発用)の検証
    if (uri.scheme == 'testingapp') {
      return true; // スキームが正しければOK
    }

    // HTTPSスキーム(本番用)の検証
    if (uri.scheme == 'https') {
      return _isValidHost(uri.host);
    }

    // その他のスキームは許可しない
    return false;
  }

  /// ホストの妥当性を検証(HTTPSスキーム用)
  bool _isValidHost(String host) {
    // 許可されたホストのリスト
    final allowedHosts = [
      // 本番環境のドメインを追加
      AppConstants.firebaseHostingDomain,
    ];

    return allowedHosts.contains(host);
  }

  @override
  Widget build(BuildContext context) {
    // MediaQueryでデバイスサイズを取得してProviderに反映
    final size = MediaQuery.sizeOf(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(responsiveDimensionsProvider.notifier).updateDimensions(size);
    });

    return MaterialApp.router(
      routerConfig: _router,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [Locale('ja', 'JP')],
      debugShowCheckedModeBanner: false,
      title: 'Testing Sample',
      theme: _buildAppTheme(),
      themeMode: ThemeMode.light,
      darkTheme: ThemeData.light(),
      // ローディングオーバーレイとして表示
      builder: (context, child) {
        return AppTextScaleLimit(
          child: Stack(
            children: [
              child ?? const SizedBox(),
              // ←修正: 初期化中またはディープリンク処理中に表示
              if (_isInitializing || _isProcessingDeepLink)
                const ColoredBox(
                  color: Colors.white,
                  child: Center(child: CircularProgressIndicator(color: MyColors.greenButton)),
                ),
            ],
          ),
        );
      },
    );
  }
}
