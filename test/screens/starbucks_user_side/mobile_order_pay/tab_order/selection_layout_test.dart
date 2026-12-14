import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/data/repository/cart.dart';
import 'package:testingapp/data/repository/product.dart';
import 'package:testingapp/provider/mobile_order_selected_product_id_provider.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/service_providers.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/pickup_method.dart';
import 'package:testingapp/screens/starbucks_user_side/mobile_order_pay/tab_order/product_selected.dart';
import 'package:testingapp/services/auth_service.dart';

import '../../../../helpers/fake_network_image.dart';
import '../../../../helpers/layout_matrix.dart';
import '../../../../helpers/tier1_screen.dart';

// 受取方法・商品選択のはみ出しを確かめる（#1400）。

class _MockCartRepository extends Mock implements CartRepository {}

class _MockProductRepository extends Mock implements ProductRepository {}

class _MockAuthService extends Mock implements AuthService {}

class _FixedSelectedProduct extends SelectedProductNotifier {
  @override
  SelectedProduct build() =>
      const SelectedProduct(id: '12', imageUrl: 'https://example.com/product.png');
}

void main() {
  testLayoutMatrix('受取方法の選択画面（ドライブスルー対象店舗）', (tester, size) async {
    final cartRepository = _MockCartRepository();
    final authService = _MockAuthService();
    when(() => authService.getUserId()).thenReturn('user-1');
    when(() => cartRepository.isStoreDriveThruAvailable(any())).thenAnswer((_) async => true);

    await pumpScreen(
      tester,
      const MobileOrderPickupMethod(),
      size: size,
      overrides: <Override>[
        cartRepositoryProvider.overrideWithValue(cartRepository),
        authServiceProvider.overrideWithValue(authService),
      ],
    );
    await tester.pumpAndSettle();
  });

  testLayoutMatrix('商品選択画面（商品名が長い・4 サイズ）', (tester, size) async {
    useFakeNetworkImages();
    final cartRepository = _MockCartRepository();
    final productRepository = _MockProductRepository();
    final authService = _MockAuthService();
    when(() => authService.getUserId()).thenReturn('user-1');
    when(() => cartRepository.getTotalItemCount(any())).thenAnswer((_) async => 0);
    when(() => productRepository.getProductDetailById(12)).thenAnswer(
      (_) async => <String, dynamic>{
        'product_id': 12,
        'product_name': 'ダーク モカ チップ クリーム フラペチーノ',
        'description': 'ほろ苦いダークモカソースとチョコレートチップを、ミルクとコーヒーとともにブレンドした一杯です。',
        'product_temperature_types': <Map<String, dynamic>>[
          <String, dynamic>{
            'temperature_types': <String, dynamic>{'type_name': 'HOT', 'temperature_type_id': 1},
          },
          <String, dynamic>{
            'temperature_types': <String, dynamic>{'type_name': 'ICE', 'temperature_type_id': 2},
          },
        ],
        'product_sizes': <Map<String, dynamic>>[
          for (final (i, name) in <String>['Short', 'Tall', 'Grande', 'Venti'].indexed)
            <String, dynamic>{
              'price': 400 + i * 50,
              'sizes': <String, dynamic>{'size_name': name, 'size_id': i + 1},
            },
        ],
      },
    );

    await pumpScreen(
      tester,
      const MobileOrderSelectedProduct(),
      size: size,
      overrides: <Override>[
        selectedProductProvider.overrideWith(_FixedSelectedProduct.new),
        productRepositoryProvider.overrideWithValue(productRepository),
        cartRepositoryProvider.overrideWithValue(cartRepository),
        authServiceProvider.overrideWithValue(authService),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('ダーク モカ チップ クリーム フラペチーノ'), findsWidgets);
  });
}
