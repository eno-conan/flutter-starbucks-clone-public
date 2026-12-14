import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:testingapp/data/repository/store_order_repository.dart';
import 'package:testingapp/provider/repository_providers.dart';
import 'package:testingapp/provider/store_account_provider.dart';

class _MockStoreOrderRepository extends Mock implements StoreOrderRepository {}

void main() {
  late _MockStoreOrderRepository repository;
  late ProviderContainer container;

  setUp(() {
    repository = _MockStoreOrderRepository();
    container = ProviderContainer(
      overrides: [storeOrderRepositoryProvider.overrideWithValue(repository)],
    );
    addTearDown(container.dispose);
  });

  group('isStoreAccountProvider', () {
    test('store_profiles に店舗番号があると、true を返すこと', () async {
      when(() => repository.getMyStoreNumber('user-1')).thenAnswer((_) async => '0002');

      final result = await container.read(isStoreAccountProvider('user-1').future);

      expect(result, isTrue);
    });

    test('store_profiles に行が無いと、false を返すこと', () async {
      when(() => repository.getMyStoreNumber('user-1')).thenAnswer((_) async => null);

      final result = await container.read(isStoreAccountProvider('user-1').future);

      expect(result, isFalse);
    });

    test('取得に失敗しても例外にならず、false（利用者側として扱う）を返すこと', () async {
      when(() => repository.getMyStoreNumber('user-1')).thenThrow(Exception('network error'));

      final result = await container.read(isStoreAccountProvider('user-1').future);

      expect(result, isFalse);
    });

    test('ユーザーごとに別々に判定すること', () async {
      when(() => repository.getMyStoreNumber('store-user')).thenAnswer((_) async => '0011');
      when(() => repository.getMyStoreNumber('normal-user')).thenAnswer((_) async => null);

      expect(await container.read(isStoreAccountProvider('store-user').future), isTrue);
      expect(await container.read(isStoreAccountProvider('normal-user').future), isFalse);
    });
  });
}
