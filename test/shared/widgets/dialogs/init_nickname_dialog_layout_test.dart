import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/data/repository/nickname_repository.dart';
import 'package:testingapp/shared/widgets/dialogs/init_nickname_dialog.dart';

import '../../../helpers/layout_matrix.dart';
import '../../../helpers/tier1_screen.dart';

class _MockNicknameRepository extends Mock implements NicknameRepository {}

class _MockSupabaseClient extends Mock implements SupabaseClient {}

void main() {
  testLayoutMatrix('ニックネーム登録ダイアログ', (tester, size) async {
    await pumpScreen(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => showInitNickNameModal(
            context,
            nicknameRepository: _MockNicknameRepository(),
            supabaseClient: _MockSupabaseClient(),
          ),
          child: const Text('open'),
        ),
      ),
      size: size,
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  });
}
