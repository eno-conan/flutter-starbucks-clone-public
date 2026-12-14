import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/repository/admin_mfa_repository.dart';
import '../data/repository/campaign_repository.dart';
import '../data/repository/card_repository.dart';
import '../data/repository/cart.dart';
import '../data/repository/e_ticket_repository.dart';
import '../data/repository/nickname_repository.dart';
import '../data/repository/order.dart';
import '../data/repository/pre_signup_repository.dart';
import '../data/repository/product.dart';
import '../data/repository/star_acquisition_repository.dart';
import '../data/repository/star_aggregations_repository.dart';
import '../data/repository/store.dart';
import '../data/repository/store_account_admin_repository.dart';
import '../data/repository/store_order_repository.dart';
import '../data/repository/user_fcm_tokens.dart';
import 'supabase_client_provider.dart';

/// ETicketRepository Provider
final eTicketRepositoryProvider = Provider<ETicketRepository>((ref) {
  return ETicketRepository(ref.watch(supabaseClientProvider));
});

/// ProductRepository Provider
final productRepositoryProvider = Provider<ProductRepository>((ref) {
  return ProductRepository(ref.watch(supabaseClientProvider));
});

/// OrderRepository Provider
final orderRepositoryProvider = Provider<OrderRepository>((ref) {
  return OrderRepository(ref.watch(supabaseClientProvider));
});

/// CartRepository Provider
final cartRepositoryProvider = Provider<CartRepository>((ref) {
  return CartRepository(ref.watch(supabaseClientProvider));
});

/// StoreRepository Provider
final storeRepositoryProvider = Provider<StoreRepository>((ref) {
  return StoreRepository(ref.watch(supabaseClientProvider));
});

/// CardRepository Provider
final cardRepositoryProvider = Provider<CardRepository>((ref) {
  return CardRepository(ref.watch(supabaseClientProvider));
});

/// NicknameRepository Provider
final nicknameRepositoryProvider = Provider<NicknameRepository>((ref) {
  return NicknameRepository(ref.watch(supabaseClientProvider));
});

/// PreSignupRepository Provider
final preSignupRepositoryProvider = Provider<PreSignupRepository>((ref) {
  return PreSignupRepository(ref.watch(supabaseClientProvider));
});

/// AdminMfaRepository Provider
final adminMfaRepositoryProvider = Provider<AdminMfaRepository>((ref) {
  return AdminMfaRepository(ref.watch(supabaseClientProvider));
});

/// StoreAccountAdminRepository Provider
final storeAccountAdminRepositoryProvider = Provider<StoreAccountAdminRepository>((ref) {
  return StoreAccountAdminRepository(ref.watch(supabaseClientProvider));
});

/// StoreOrderRepository Provider
final storeOrderRepositoryProvider = Provider<StoreOrderRepository>((ref) {
  return StoreOrderRepository(ref.watch(supabaseClientProvider));
});

/// UserFcmTokenRepository Provider
final userFcmTokenRepositoryProvider = Provider<UserFcmTokenRepository>((ref) {
  return UserFcmTokenRepository(ref.watch(supabaseClientProvider));
});

/// StarAcquisitionRepository Provider
final starAcquisitionRepositoryProvider = Provider<StarAcquisitionRepository>((ref) {
  return StarAcquisitionRepository(ref.watch(supabaseClientProvider));
});

/// StarAggregationsRepository Provider
final starAggregationsRepositoryProvider = Provider<StarAggregationsRepository>((ref) {
  return StarAggregationsRepository(ref.watch(supabaseClientProvider));
});

/// CampaignRepository Provider
final campaignRepositoryProvider = Provider<CampaignRepository>((ref) {
  return CampaignRepository(ref.watch(supabaseClientProvider));
});
