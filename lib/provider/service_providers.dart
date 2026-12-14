import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:passkeys/authenticator.dart';

import '../app/env/env.dart';
import '../core/services/device/device_id_service.dart';
import '../services/auth_service.dart';
import '../services/crashlytics_user_sync_service.dart';
import '../services/fcm_token_sync_service.dart';
import '../services/home/campaign_service.dart';
import '../services/home/star_aggregations_cache_service.dart';
import '../services/home/star_points_cache_service.dart';
import '../services/mobile_order_pay/conversational_order/conversational_order_service.dart';
import '../services/mobile_order_pay/conversational_order/order_assistant_gateway.dart';
import '../services/mobile_order_pay/conversational_order/remote_order_assistant_gateway.dart';
import '../services/mobile_order_pay/conversational_order/stub_order_assistant_gateway.dart';
import '../services/mobile_order_pay/order_creation_service.dart';
import '../services/mobile_order_pay/order_settlement_service.dart';
import '../services/mobile_order_pay/order_validation_service.dart';
import '../services/mobile_order_pay/star_acquisition_service.dart';
import '../services/mobile_order_pay/store/store_cache_service.dart';
import '../services/mobile_order_pay/store/store_service.dart';
import '../services/mobile_order_pay/store/tab_close_distance_store_service.dart';
import '../services/mobile_order_pay/store/update_cart_service.dart';
import '../services/mobile_order_pay/tab_order/product_catalog_service.dart';
import '../services/notification_permission_service.dart';
import '../services/notification_setting_service.dart';
import '../services/passkey_auth_service.dart';
import '../services/passkey_prompt_policy.dart';
import '../services/rewards/star_history_service.dart';
import 'repository_providers.dart';
import 'supabase_client_provider.dart';

/// DeviceIdService Provider
///
/// 状態を持たないが、画面からデバイスIDを取得する箇所をテストで差し替えられるようにする。
final deviceIdServiceProvider = Provider<DeviceIdService>((ref) {
  return DeviceIdService();
});

/// AuthService Provider
final authServiceProvider = Provider<AuthService>((ref) {
  return AuthService(ref.watch(supabaseClientProvider), ref.watch(userFcmTokenRepositoryProvider));
});

/// NotificationPermissionService Provider
final notificationPermissionServiceProvider = Provider<NotificationPermissionService>((ref) {
  return NotificationPermissionService(ref.watch(authServiceProvider));
});

/// FcmTokenSyncService Provider
///
/// 認証状態の変化を起点にFCMトークン登録を一元管理する。
/// アプリ起動時に `start()` を1回だけ呼び出すこと。
final fcmTokenSyncServiceProvider = Provider<FcmTokenSyncService>((ref) {
  return FcmTokenSyncService(
    ref.watch(supabaseClientProvider),
    ref.watch(notificationPermissionServiceProvider),
  );
});

/// CrashlyticsUserSyncService Provider
///
/// 認証状態の変化を起点にCrashlyticsのユーザー識別子を一元管理する。
/// アプリ起動時に `start()` を1回だけ呼び出すこと。
final crashlyticsUserSyncServiceProvider = Provider<CrashlyticsUserSyncService>((ref) {
  return CrashlyticsUserSyncService(ref.watch(supabaseClientProvider));
});

/// PasskeyAuthenticator Provider
///
/// OS 側の WebAuthn セレモニーを実行するプラグイン。
/// 複数生成する必要はないためアプリ全体で1インスタンスを共有する。
final passkeyAuthenticatorProvider = Provider<PasskeyAuthenticator>((ref) {
  return PasskeyAuthenticator();
});

/// PasskeyAuthService Provider
final passkeyAuthServiceProvider = Provider<PasskeyAuthService>((ref) {
  return PasskeyAuthService(
    ref.watch(supabaseClientProvider),
    ref.watch(passkeyAuthenticatorProvider),
  );
});

/// PasskeyPromptPolicy Provider
///
/// 「このアプリ起動で提案済みか」を保持するため、アプリ全体で1インスタンスを共有する。
final passkeyPromptPolicyProvider = Provider<PasskeyPromptPolicy>((ref) {
  return PasskeyPromptPolicy(ref.watch(supabaseClientProvider));
});

/// OrderService Provider
final orderServiceProvider = Provider<OrderService>((ref) {
  return OrderService(ref.watch(orderRepositoryProvider));
});

/// StarAcquisitionService Provider
final starAcquisitionServiceProvider = Provider<StarAcquisitionService>((ref) {
  return StarAcquisitionService(
    ref.watch(supabaseClientProvider),
    ref.watch(starAcquisitionRepositoryProvider),
  );
});

/// OrderValidationService Provider
final orderValidationServiceProvider = Provider<OrderValidationService>((ref) {
  return OrderValidationService(ref.watch(storeRepositoryProvider));
});

/// OrderSettlementService Provider
final orderSettlementServiceProvider = Provider<OrderSettlementService>((ref) {
  return OrderSettlementService(
    ref.watch(orderServiceProvider),
    ref.watch(starAcquisitionServiceProvider),
    ref.watch(cartRepositoryProvider),
    ref.watch(authServiceProvider),
  );
});

/// CampaignService Provider
final campaignServiceProvider = Provider<CampaignService>((ref) {
  return CampaignService(ref.watch(supabaseClientProvider), ref.watch(campaignRepositoryProvider));
});

/// StarPointsCacheService Provider
final starPointsCacheServiceProvider = Provider<StarPointsCacheService>((ref) {
  return StarPointsCacheService(ref.watch(supabaseClientProvider), ref.watch(authServiceProvider));
});

/// StarAggregationsCacheService Provider
final starAggregationsCacheServiceProvider = Provider<StarAggregationsCacheService>((ref) {
  return StarAggregationsCacheService(
    ref.watch(supabaseClientProvider),
    ref.watch(starAggregationsRepositoryProvider),
  );
});

/// StoreCacheService Provider
final storeCacheServiceProvider = Provider<StoreCacheService>((ref) {
  return StoreCacheService(ref.watch(storeRepositoryProvider));
});

/// StoreService Provider
final storeServiceProvider = Provider<StoreService>((ref) {
  return StoreService(ref.watch(storeRepositoryProvider));
});

/// ProductCatalogService Provider
final productCatalogServiceProvider = Provider<ProductCatalogService>((ref) {
  return ProductCatalogService(ref.watch(productRepositoryProvider));
});

/// CloseDistanceStoreService Provider
final closeDistanceStoreServiceProvider = Provider<CloseDistanceStoreService>((ref) {
  return CloseDistanceStoreService(ref.watch(supabaseClientProvider));
});

/// CartService Provider
final cartServiceProvider = Provider<CartService>((ref) {
  return CartService(ref.watch(supabaseClientProvider), ref.watch(cartRepositoryProvider));
});

/// NotificationSettingService Provider
final notificationSettingServiceProvider = Provider<NotificationSettingService>((ref) {
  return NotificationSettingService(ref.watch(userFcmTokenRepositoryProvider));
});

/// StarRewardExpirationDateRetainedStarsHistoriesService Provider
final starHistoryServiceProvider = Provider<StarRewardExpirationDateRetainedStarsHistoriesService>((
  ref,
) {
  return StarRewardExpirationDateRetainedStarsHistoriesService(ref.watch(supabaseClientProvider));
});

/// OrderAssistantGateway Provider
///
/// 会話注文の発話解釈。ルートの .env に ORDER_ASSISTANT_URL があれば、そのサーバーを使い、
/// 呼び出しに失敗した場合はスタブで解釈して会話を継続する。未設定ならスタブのみで解釈する。
/// 接続先は Supabase Edge Function（orderAssistant, Claude）。
final orderAssistantGatewayProvider = Provider<OrderAssistantGateway>((ref) {
  const stub = StubOrderAssistantGateway();
  final orderAssistantUrl = Env.orderAssistantUrl.trim();
  if (orderAssistantUrl.isEmpty) {
    return stub;
  }
  final supabase = ref.watch(supabaseClientProvider);
  return FallbackOrderAssistantGateway(
    primary: RemoteOrderAssistantGateway(
      baseUrl: orderAssistantUrl,
      accessToken: () => supabase.auth.currentSession?.accessToken,
    ),
    fallback: stub,
  );
});

/// ConversationalOrderService Provider
final conversationalOrderServiceProvider = Provider<ConversationalOrderService>((ref) {
  return ConversationalOrderService(
    ref.watch(productRepositoryProvider),
    ref.watch(storeRepositoryProvider),
    ref.watch(cartRepositoryProvider),
    ref.watch(orderRepositoryProvider),
    ref.watch(authServiceProvider),
  );
});
