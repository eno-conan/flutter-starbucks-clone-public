import 'package:testingapp/screens/starbucks_user_side/gift/gift_screen.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

void main() {
  testLayoutMatrix('Gift 画面', (tester, size) async {
    await pumpScreen(tester, const Gift(), size: size);
  });
}
