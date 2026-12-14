import 'package:flutter/material.dart';

import 'app_dialog.dart';

/// エラーダイアログを表示
void showErrorDialog(BuildContext context, String message) {
  showAppAlertDialog(context, title: 'エラー', message: message);
}
