import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:testingapp/shared/widgets/app_text_scale_limit.dart';

void main() {
  group('AppTextScaleLimit', () {
    Future<double> effectiveScale(WidgetTester tester, double deviceScale) async {
      tester.platformDispatcher.textScaleFactorTestValue = deviceScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      late TextScaler scaler;

      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => AppTextScaleLimit(child: child!),
          home: Builder(
            builder: (context) {
              scaler = MediaQuery.textScalerOf(context);
              return const SizedBox();
            },
          ),
        ),
      );
      return scaler.scale(10) / 10;
    }

    testWidgets('端末の設定が上限を超える場合は、1.3 倍にすること', (tester) async {
      expect(await effectiveScale(tester, 2), closeTo(1.3, 0.001));
    });

    testWidgets('上限以下の設定は、そのまま反映すること', (tester) async {
      expect(await effectiveScale(tester, 1.15), closeTo(1.15, 0.001));
    });
  });
}
