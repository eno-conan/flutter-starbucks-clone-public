import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/services/device/device_id_service.dart';
import 'service_providers.dart';

/// パスキーの利用可否と登録済み一覧を保持する状態
class PasskeyState {
  const PasskeyState({
    this.isAvailable = false,
    this.hasCheckedAvailability = false,
    this.passkeys = const <Passkey>[],
    this.isLoading = false,
  });

  /// この端末でパスキーが使えるか
  final bool isAvailable;

  /// 利用可否の判定が済んでいるか（判定前にボタンを出さないための区別）
  final bool hasCheckedAvailability;

  /// サーバに登録されているパスキーの一覧
  final List<Passkey> passkeys;

  /// 一覧取得・登録・削除の実行中かどうか
  final bool isLoading;

  /// パスキーの導線を出してよいか
  ///
  /// 判定前は [isAvailable] が false のため実害はないが、
  /// 「判定が済んでいて、かつ使える」という意図をここに1箇所だけ持たせる。
  /// 画面ごとに `isAvailable` の読み方が分かれないよう、参照側はこのゲッターを使う。
  bool get canUsePasskey => hasCheckedAvailability && isAvailable;

  /// パスキーが使えないと確定しているか（利用不可の案内を出す判定）
  bool get isConfirmedUnavailable => hasCheckedAvailability && !isAvailable;

  PasskeyState copyWith({
    bool? isAvailable,
    bool? hasCheckedAvailability,
    List<Passkey>? passkeys,
    bool? isLoading,
  }) {
    return PasskeyState(
      isAvailable: isAvailable ?? this.isAvailable,
      hasCheckedAvailability: hasCheckedAvailability ?? this.hasCheckedAvailability,
      passkeys: passkeys ?? this.passkeys,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

/// パスキーの状態を管理する Notifier
///
/// 失敗は状態に溜め込まず `PasskeyException` として呼び出し元へ投げ返す。
/// 表示するメッセージは画面ごとに変わるため、UI 側で判断させる。
class PasskeyNotifier extends Notifier<PasskeyState> {
  @override
  PasskeyState build() {
    return const PasskeyState();
  }

  /// この端末でパスキーが使えるかを判定して状態へ反映する
  ///
  /// 判定結果を返すのは、判定直後に `ref` を触らずに結果を使いたい呼び出し元
  /// （ホーム画面の登録提案）があるため。状態の参照だけでよい画面は
  /// 戻り値を無視して `PasskeyState.canUsePasskey` を読めばよい。
  Future<bool> checkAvailability() async {
    final available = await ref.read(passkeyAuthServiceProvider).isAvailable();
    state = state.copyWith(isAvailable: available, hasCheckedAvailability: true);
    return available;
  }

  /// 登録済みパスキーの一覧を取得する
  Future<void> loadPasskeys() async {
    state = state.copyWith(isLoading: true);
    try {
      final passkeys = await ref.read(passkeyAuthServiceProvider).list();
      state = state.copyWith(passkeys: passkeys, isLoading: false);
    } catch (_) {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  /// パスキーを登録し、一覧を更新する
  ///
  /// [friendlyName] を省略した場合は端末名をラベルにする。
  Future<void> register({String? friendlyName}) async {
    state = state.copyWith(isLoading: true);
    try {
      final label = friendlyName ?? await DeviceIdService().getDeviceName();
      await ref.read(passkeyAuthServiceProvider).register(friendlyName: label);
      state = state.copyWith(isLoading: false);
    } catch (_) {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }

  /// パスキーを削除し、一覧を更新する
  Future<void> delete(String passkeyId) async {
    state = state.copyWith(isLoading: true);
    try {
      await ref.read(passkeyAuthServiceProvider).delete(passkeyId);
      state = state.copyWith(isLoading: false);
      await loadPasskeys();
    } catch (_) {
      state = state.copyWith(isLoading: false);
      rethrow;
    }
  }
}

/// パスキーの状態 Provider
final passkeyStateProvider = NotifierProvider<PasskeyNotifier, PasskeyState>(PasskeyNotifier.new);
