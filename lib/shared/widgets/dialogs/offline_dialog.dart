import 'package:flutter/material.dart';
import '../../../constants/my_colors.dart';
import '../texts/my_custom_text.dart';

///オフライン時のダイアログ
void showOfflineDialog(BuildContext context) {
  showDialog<void>(
    context: context,
    barrierColor: Colors.black54,
    builder: (BuildContext context) {
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
          padding: const EdgeInsets.symmetric(horizontal: 25, vertical: 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: .start,
            children: [
              const MyCustomText(text: '通信エラーが発生しました', fontSize: 20, fontWeight: FontWeight.bold),
              const SizedBox(height: 4),
              const MyCustomText(text: 'インターネット接続をご確認の上、再度お試しください', fontSize: 14, softwrap: true),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: .end,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: FilledButton.styleFrom(
                        backgroundColor: MyColors.greenButton,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        minimumSize: const Size(0, 35),
                      ),
                      child: const MyCustomText(text: 'OK', textColor: Colors.white),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}
