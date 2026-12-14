import 'package:flutter/material.dart';

/// エラー表示用の画面
///
/// [onBackToHome] を渡すとホームへ戻るボタンを表示する。
/// 画面内のデータ取得失敗など、その場に留まってよいケースでは省略する。
class ErrorScreen extends StatelessWidget {
  const ErrorScreen({super.key, required this.error, this.onBackToHome});
  final String error;

  /// ホームへ戻る操作。null の場合はボタンを表示しない
  final VoidCallback? onBackToHome;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SizedBox(
        height: MediaQuery.of(context).size.height,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text('Error: $error'),
              if (onBackToHome != null) ...[
                const SizedBox(height: 24),
                ElevatedButton(onPressed: onBackToHome, child: const Text('ホームに戻る')),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
