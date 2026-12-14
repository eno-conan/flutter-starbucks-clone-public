import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../constants/my_colors.dart';
import '../../../../core/services/logger_service.dart';
import '../../../../provider/service_providers.dart';
import '../../../../provider/supabase_client_provider.dart';
import '../../../../services/notification_setting_service.dart';
import '../../../../shared/widgets/headers/fixed_header.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';

///通知設定画面
class SwitchNotifySetting extends StatelessWidget {
  const SwitchNotifySetting({super.key});
  static String routeName = 'setting_page_switch_notify_setting';

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvoked: (didPop) {
        if (didPop) {
          return;
        }
        context.pop();
      },
      child: FixedHeaderCommonComponent(
        isLeadingIcon: true,
        onIconPressed: () {
          context.pop(context);
        },
        headerText: '通知設定',
        body: _Content(),
        isFab: false,
      ),
    );
  }
}

class _Content extends ConsumerStatefulWidget {
  const _Content();

  @override
  ConsumerState<_Content> createState() => _ContentState();
}

/// 通知設定は端末ごとに持つ。
///
/// 同じユーザーが複数の端末でログインしていても、この画面で変えるのは
/// 「いま操作している端末」の設定だけ。他の端末の設定は変更しない。
class _ContentState extends ConsumerState<_Content> {
  // 通知の状態を管理するための変数
  bool _isNotificationEnabled = false;
  // リポジトリのインスタンス
  late final NotificationSettingService _repository;
  // ユーザーID（認証情報から取得する）
  late final String _userId;
  // この端末のデバイスID（取得できるまでは null）
  String? _deviceId;
  // データのロード状態
  bool _isLoading = true;
  // この端末の通知設定を読み込めたか
  //
  // 読み込めていないときに保存すると、画面の初期値（オフ）で実際の設定を
  // 上書きしてしまう。読み込めた場合だけ操作・保存を許可する。
  bool _isLoaded = false;
  // 利用者が実際にスイッチを操作したか（操作していなければ保存しない）
  bool _hasChanged = false;

  @override
  void initState() {
    super.initState();
    _initializeData();
  }

  // データの初期化処理
  Future<void> _initializeData() async {
    // リポジトリとユーザー情報の取得
    _repository = ref.read(notificationSettingServiceProvider);
    _userId = ref.read(supabaseClientProvider).auth.currentUser?.id ?? '';
    final deviceIdService = ref.read(deviceIdServiceProvider);

    if (_userId.isEmpty) {
      setState(() {
        _isLoading = false;
      });
      return;
    }

    try {
      // この端末の通知設定を取得
      final deviceId = await deviceIdService.getDeviceId();
      final userFcmToken = await _repository.getNotificationStatus(
        userId: _userId,
        deviceId: deviceId,
      );
      if (!mounted) {
        return;
      }
      if (userFcmToken == null) {
        // FCMトークンの登録前など。保存先の行が無いので操作させない
        LoggerService.warn('この端末の通知設定が見つかりませんでした');
      }
      setState(() {
        _deviceId = deviceId;
        _isNotificationEnabled = userFcmToken?.isNotify ?? false;
        _isLoaded = userFcmToken != null;
        _isLoading = false;
      });
    } catch (e) {
      LoggerService.warn('通知設定の取得に失敗しました: $e');
      if (!mounted) {
        return;
      }
      setState(() {
        _isLoading = false;
      });
    }
  }

  // 通知設定の切り替え処理
  void _toggleNotification(bool value) {
    setState(() {
      _isNotificationEnabled = value;
      _hasChanged = true;
    });
  }

  @override
  void dispose() {
    // ウィジェットが破棄される際にデータベースを更新
    _updateNotificationSetting();
    super.dispose();
  }

  // データベースの通知設定を更新（この端末の行だけ）
  Future<void> _updateNotificationSetting() async {
    final deviceId = _deviceId;
    // 読み込めていない、または操作していないときは保存しない
    if (_userId.isEmpty || deviceId == null || !_isLoaded || !_hasChanged) {
      return;
    }
    try {
      await _repository.updateNotificationStatus(
        userId: _userId,
        deviceId: deviceId,
        status: _isNotificationEnabled,
      );
    } catch (e) {
      LoggerService.warn('通知設定の更新に失敗しました: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // ロード中の表示
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    return Column(
      crossAxisAlignment: .start,
      children: [
        const SizedBox(height: 15),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 15),
          child: Row(
            children: [
              const MyCustomText(text: '通知する', fontSize: 16, fontWeight: FontWeight.bold),
              const Spacer(),
              Transform.scale(
                scale: 1.0,
                child: CupertinoSwitch(
                  value: _isNotificationEnabled,
                  onChanged: _isLoaded ? _toggleNotification : null,
                  activeColor: MyColors.greenButton,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
