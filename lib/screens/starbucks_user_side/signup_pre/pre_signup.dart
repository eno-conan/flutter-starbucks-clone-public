import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../constants/design_tokens.g.dart';
import '../../../constants/my_colors.dart';
import '../../../constants/route_paths.dart';
import '../../../core/services/logger_service.dart';
import '../../../provider/repository_providers.dart';
import '../../../shared/widgets/indicators/circular_progress_indicator.dart';
import '../../../shared/widgets/texts/my_custom_text.dart';
import 'pre_signup_completion.dart';

/// 新規会員登録の仮登録メール送信フォーム
class PreSignUp extends StatefulWidget {
  const PreSignUp({super.key});
  static String routeName = RoutePaths.preSignup;

  @override
  State<PreSignUp> createState() => _PreSignUpState();
}

class _PreSignUpState extends State<PreSignUp> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: false, // キーボードが画面コンテンツの上にかぶせる（OverPixel防止にもなる）
      appBar: AppBar(
        scrolledUnderElevation: 0, //背景色が灰色になるのを防ぐオプション
        backgroundColor: Colors.white,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new),
          onPressed: () => context.pop(),
        ),
      ),
      // 文字を大きくするとフォームが画面に収まらないので、ヘッダーを残してフォームだけスクロールさせる
      body: SafeArea(
        child: Column(
          children: const [
            _Header(),
            Expanded(child: SingleChildScrollView(child: _Form())),
          ],
        ),
      ),
    );
  }
}

/// ヘッダー
class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    // 少し浮かせる
    return Material(
      elevation: 1.0,
      child: Container(
        width: double.infinity,
        color: Colors.white,
        padding: const EdgeInsets.only(left: 15, right: 15, bottom: 10),
        child: const MyCustomText(text: '会員登録', fontSize: 28),
      ),
    );
  }
}

//　フォーム
class _Form extends StatefulWidget {
  const _Form();

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _emailController = TextEditingController();
  bool _isAgreed = false;
  String? _emailError;
  bool _isFormValid = false;

  @override
  void initState() {
    super.initState();
    _emailController.addListener(_updateFormValidity);
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  void _updateFormValidity() {
    setState(() {
      // フォームが有効かどうかをチェック（メールアドレスの形式が正しく、利用規約に同意している）
      _isFormValid = _isEmailValid(_emailController.text) && _isAgreed;
    });
  }

  bool _isEmailValid(String email) {
    // 簡単な正規表現でメールアドレスを検証
    return RegExp(r'^.+@.+\..+$').hasMatch(email);
  }

  void _validateEmail() {
    if (!_isEmailValid(_emailController.text) && _emailController.text.isNotEmpty) {
      setState(() {
        _emailError = '不正なメールアドレス';
      });
    } else {
      setState(() {
        _emailError = null;
      });
    }
    _updateFormValidity();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: .start,
          children: [
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8.0),
              child: Text(
                'メールによる本人確認を行います。\nこのメールアドレスはMy Starbucksのログインに必要になります。',
                style: TextStyle(fontSize: 16),
              ),
            ),
            const SizedBox(height: 16),
            const Text('メールアドレス', style: TextStyle(fontSize: 16)),
            TextFormField(
              controller: _emailController,
              decoration: InputDecoration(
                focusColor: MyColors.greenText,
                fillColor: MyColors.greenText,
                hoverColor: MyColors.greenText,
                enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.grey)),
                errorText: _emailError,
                errorStyle: TextStyle(color: Colors.red),
              ),
              keyboardType: TextInputType.emailAddress,
              onChanged: (value) {
                setState(() {}); // リアルタイムで表示を更新
              },
              onFieldSubmitted: (value) => _validateEmail(),
              onTap: () {
                // 必要に応じて処理を追加
              },
              onEditingComplete: () => _validateEmail(),
            ),
            const SizedBox(height: 8),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16.0),
              child: Text(
                '受信設定をされている場合は、「starbucks.co.jp」からのメールが受け取れる設定であることを事前にご確認ください。',
                style: TextStyle(fontSize: 14),
              ),
            ),
            const SizedBox(height: 16),
            const Text('利用規約', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            Row(
              children: [
                Transform.scale(
                  scale: 1.6,
                  child: Checkbox(
                    value: _isAgreed,
                    onChanged: (value) {
                      setState(() {
                        _isAgreed = value ?? false;
                        _updateFormValidity();
                      });
                    },
                    side: BorderSide(color: MyColors.greenButton, width: 0.8),
                    activeColor: MyColors.greenButton,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                  ),
                ),
                const Expanded(child: Text('以下の利用規約に同意する', style: TextStyle(fontSize: 16))),
              ],
            ),
            const Padding(
              padding: EdgeInsets.only(left: 32.0),
              child: Text(
                'My Starbucks利用規約',
                style: TextStyle(fontSize: 16, color: DesignTokens.colorSemanticActionPrimary),
              ),
            ),
            const SizedBox(height: 24),
            const Text('こちらでよろしいでしょうか', style: TextStyle(fontSize: 14)),
            if (_emailController.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8.0),
                child: MyCustomText(
                  text: _emailController.text,
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                ),
              ),
            const SizedBox(height: 32),
            _ButtonSendEmail(isFormValid: _isFormValid, email: _emailController.text), // メール送信ボタン
          ],
        ),
      ),
    );
  }
}

// メール送信ボタン
class _ButtonSendEmail extends ConsumerWidget {
  const _ButtonSendEmail({required this.isFormValid, required this.email});
  final bool isFormValid;
  final String email;

  // 登録済メールアドレスを検索し、同一のアドレスが存在するか判定
  // 戻り値: true=ユニーク / false=登録済み / null=エラー
  Future<bool?> _isUniqueEmailAddress(WidgetRef ref) async {
    try {
      final preSignupRepository = ref.read(preSignupRepositoryProvider);
      final response = await preSignupRepository.checkEmailExists(email);
      // レスポンスデータの型と値をログ出力（原因調査用）
      LoggerService.info(
        'checkEmailExists response: status=${response.status}, '
        'dataType=${response.data?.runtimeType}, data=${response.data}',
      );
      // supabase_flutter v2 系は 4xx/5xx で FunctionException を throw するが念のため
      if (response.status == 429) {
        return null;
      }
      // response.data は Map<String, dynamic> のはずだが、
      // String で返ってくるケースに備えてフォールバック
      final dynamic raw = response.data;
      late Map<String, dynamic> data;
      if (raw is Map<String, dynamic>) {
        data = raw;
      } else if (raw is String) {
        data = jsonDecode(raw) as Map<String, dynamic>;
      } else {
        LoggerService.warn('checkEmailExists: unexpected data type: ${raw?.runtimeType}');
        return null;
      }
      return !(data['exists'] as bool);
    } on FunctionException catch (e) {
      LoggerService.warn('checkEmailExists FunctionException: status=${e.status}');
      return null;
    } catch (e) {
      LoggerService.warn('checkEmailExists unexpected error: $e');
      return null;
    }
  }

  //仮会員として、テーブルへ情報登録
  Future<void> _handleSendEmail(BuildContext context, WidgetRef ref) async {
    // Edge Function createPreSignupUser で仮登録(トークンはサーバーが生成。登録をトリガーにしてメール送信)
    final preSignupRepository = ref.read(preSignupRepositoryProvider);
    final response = await preSignupRepository.insertPreSignupUser(email);
    if (kDebugMode) {
      LoggerService.info('仮会員登録完了: $response');
    }
  }

  void navigateToCompletePage(BuildContext context) {
    context.push(PreSignUpCompletion.routeName, extra: {'email': email});
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Center(
      child: FilledButton(
        onPressed: isFormValid
            ? () async {
                showCircularProgressIndicator(context);
                try {
                  final isUnique = await _isUniqueEmailAddress(ref);
                  if (!context.mounted) {
                    return;
                  }
                  if (isUnique == null) {
                    // サーバーエラー・レート制限
                    context.pop();
                    _showServerErrorDialog(context);
                  } else if (isUnique) {
                    await _handleSendEmail(context, ref);
                    if (!context.mounted) {
                      return;
                    }
                    navigateToCompletePage(context);
                  } else {
                    context.pop();
                    _showAlreadyInputRegisteredEmailAddressDialog(context);
                  }
                } on FunctionException catch (e) {
                  // createPreSignupUser の失敗。本文（メールアドレスを含みうる）は出さず、status だけ記録する
                  LoggerService.warn('仮会員登録処理でエラーが発生しました。: status=${e.status}');
                  if (!context.mounted) {
                    return;
                  }
                  context.pop();
                  if (e.status == 409) {
                    // 登録済み（checkEmailExists の直後に別経路で登録された場合など）
                    _showAlreadyInputRegisteredEmailAddressDialog(context);
                  } else {
                    // 429（回数超過）・503（障害）・400/500 など
                    _showServerErrorDialog(context);
                  }
                } catch (e) {
                  LoggerService.warn('仮会員登録処理でエラーが発生しました。: ${e.runtimeType}');
                  if (!context.mounted) {
                    return;
                  }
                  context.pop();
                  _showServerErrorDialog(context);
                }
              }
            : null,
        style: FilledButton.styleFrom(
          backgroundColor: isFormValid
              ? MyColors.greenButton
              : DesignTokens.colorSemanticTextDisabled,
          minimumSize: const Size(0, 60),
          padding: const EdgeInsets.symmetric(horizontal: 25),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        ),
        child: const MyCustomText(
          text: '送信する',
          fontSize: 18.0,
          fontWeight: FontWeight.w500,
          textColor: Colors.white,
        ),
      ),
    );
  }
}

// サーバーエラー・レート制限時のダイアログ
void _showServerErrorDialog(BuildContext context) {
  showDialog<void>(
    context: context,
    barrierColor: Colors.black54,
    builder: (BuildContext context) {
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16),
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
          padding: const EdgeInsets.symmetric(horizontal: 25, vertical: 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const MyCustomText(text: 'エラーが発生しました。', fontSize: 24),
              const SizedBox(height: 10),
              const MyCustomText(text: 'しばらく時間をおいてから再度お試しください。', fontSize: 14, softwrap: true),
              const SizedBox(height: 30),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () => context.pop(),
                  style: FilledButton.styleFrom(
                    backgroundColor: MyColors.greenButton,
                    padding: const EdgeInsets.symmetric(horizontal: 25),
                    minimumSize: const Size(0, 35),
                  ),
                  child: const MyCustomText(text: 'OK', fontSize: 16, textColor: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

// 登録済メールアドレスが入力された場合のダイアログ表示
void _showAlreadyInputRegisteredEmailAddressDialog(BuildContext context) {
  showDialog<void>(
    context: context,
    barrierColor: Colors.black54,
    builder: (BuildContext context) {
      return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16), // デフォルト:40
        child: Container(
          width: double.infinity,
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
          padding: const EdgeInsets.symmetric(horizontal: 25, vertical: 30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: .start,
            children: [
              const MyCustomText(text: 'エラーが発生しました。', fontSize: 24),
              const SizedBox(height: 10),
              const MyCustomText(text: 'ご入力されたメールアドレスは既に登録されています。', fontSize: 14, softwrap: true),
              const SizedBox(height: 30),
              Align(
                // ← 追加
                alignment: Alignment.centerRight,
                child: FilledButton(
                  onPressed: () {
                    context.pop();
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: MyColors.greenButton,
                    padding: const EdgeInsets.symmetric(horizontal: 25),
                    minimumSize: const Size(0, 35), //垂直方向の余白調整
                  ),
                  child: const MyCustomText(text: 'OK', fontSize: 16, textColor: Colors.white),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
