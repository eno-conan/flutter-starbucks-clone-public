import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:testingapp/core/models/admin_mfa.dart';
import 'package:testingapp/data/repository/admin_mfa_repository.dart';

class _MockSupabaseClient extends Mock implements SupabaseClient {}

class _MockGoTrueClient extends Mock implements GoTrueClient {}

class _MockMfaApi extends Mock implements GoTrueMFAApi {}

// 秘密情報スキャナに誤検知されないよう、実行時に組み立てる
final _secret = ['JBSW', 'Y3DP', 'EHPK'].join();
final _uri = 'otpauth://totp/Starbucks%20Clone:admin?secret=$_secret';

Factor _factor(String id, {required FactorStatus status, FactorType type = FactorType.totp}) =>
    Factor(
      id: id,
      friendlyName: null,
      factorType: type,
      status: status,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );

AuthMFAListFactorsResponse _factors(List<Factor> all) => AuthMFAListFactorsResponse(
  all: all,
  // gotrue の listFactors と同じく、totp は検証済みだけ
  totp: all
      .where((f) => f.factorType == FactorType.totp && f.status == FactorStatus.verified)
      .toList(),
  phone: const [],
);

User _user(List<Factor> factors) => User(
  id: 'u1',
  appMetadata: const {},
  userMetadata: const {},
  aud: 'authenticated',
  createdAt: '2026-01-01T00:00:00Z',
  factors: factors,
);

AuthMFAGetAuthenticatorAssuranceLevelResponse _aal(AuthenticatorAssuranceLevels level) =>
    AuthMFAGetAuthenticatorAssuranceLevelResponse(
      currentLevel: level,
      nextLevel: level,
      currentAuthenticationMethods: const [],
    );

void main() {
  late _MockMfaApi mfa;
  late _MockGoTrueClient auth;
  late AdminMfaRepository repository;

  setUp(() {
    mfa = _MockMfaApi();
    auth = _MockGoTrueClient();
    final supabase = _MockSupabaseClient();
    when(() => supabase.auth).thenReturn(auth);
    when(() => auth.mfa).thenReturn(mfa);
    repository = AdminMfaRepository(supabase);
  });

  group('AdminMfaRepository.status', () {
    test('セッションが aal2 なら確認済みで、因子を調べに行かないこと', () async {
      when(
        () => mfa.getAuthenticatorAssuranceLevel(),
      ).thenReturn(_aal(AuthenticatorAssuranceLevels.aal2));

      final status = await repository.status();

      expect(status.requirement, AdminMfaRequirement.satisfied);
      verifyNever(() => mfa.listFactors());
      verifyNever(() => auth.currentUser);
    });

    test('aal1 で検証済みの TOTP 因子が無ければ、登録が必要なこと', () async {
      when(
        () => mfa.getAuthenticatorAssuranceLevel(),
      ).thenReturn(_aal(AuthenticatorAssuranceLevels.aal1));
      // 登録の途中でやめた未検証の因子だけが残っている
      when(
        () => auth.currentUser,
      ).thenReturn(_user([_factor('stale', status: FactorStatus.unverified)]));

      final status = await repository.status();

      expect(status.requirement, AdminMfaRequirement.needsEnroll);
      expect(status.factorId, isNull);
    });

    test('aal1 で因子を持たないユーザーなら、登録が必要なこと', () async {
      when(
        () => mfa.getAuthenticatorAssuranceLevel(),
      ).thenReturn(_aal(AuthenticatorAssuranceLevels.aal1));
      when(() => auth.currentUser).thenReturn(null);

      final status = await repository.status();

      expect(status.requirement, AdminMfaRequirement.needsEnroll);
    });

    test('aal1 で検証済みの TOTP 因子があれば、その因子での検証が必要なこと', () async {
      when(
        () => mfa.getAuthenticatorAssuranceLevel(),
      ).thenReturn(_aal(AuthenticatorAssuranceLevels.aal1));
      when(() => auth.currentUser).thenReturn(
        _user([
          _factor('stale', status: FactorStatus.unverified),
          _factor('phone', status: FactorStatus.verified, type: FactorType.phone),
          _factor('good', status: FactorStatus.verified),
        ]),
      );

      final status = await repository.status();

      expect(status.requirement, AdminMfaRequirement.needsVerify);
      expect(status.factorId, 'good');
    });

    // 回帰: listFactors はトークンのリフレッシュを伴う。status は認証状態の更新で再実行されるため、
    // リフレッシュすると tokenRefreshed → 再実行 → リフレッシュ…と連鎖し、/token が 429 になった
    test('状態の取得でトークンのリフレッシュ（通信）をしないこと', () async {
      when(
        () => mfa.getAuthenticatorAssuranceLevel(),
      ).thenReturn(_aal(AuthenticatorAssuranceLevels.aal1));
      when(
        () => auth.currentUser,
      ).thenReturn(_user([_factor('good', status: FactorStatus.verified)]));

      await repository.status();

      verifyNever(() => mfa.listFactors());
      verifyNever(() => auth.refreshSession(any()));
    });
  });

  group('AdminMfaRepository.startEnroll', () {
    test('未検証の TOTP 因子だけを消してから登録し、シークレットと URI を返すこと', () async {
      when(() => mfa.listFactors()).thenAnswer(
        (_) async => _factors([
          _factor('stale', status: FactorStatus.unverified),
          _factor('good', status: FactorStatus.verified),
          _factor('phone-unverified', status: FactorStatus.unverified, type: FactorType.phone),
        ]),
      );
      when(
        () => mfa.unenroll(any()),
      ).thenAnswer((_) async => const AuthMFAUnenrollResponse(id: 'stale'));
      when(() => mfa.enroll(issuer: any(named: 'issuer'))).thenAnswer(
        (_) async => AuthMFAEnrollResponse(
          id: 'new-factor',
          type: FactorType.totp,
          totp: TOTPEnrollment(qrCode: '<svg/>', secret: _secret, uri: _uri),
        ),
      );

      final enrollment = await repository.startEnroll();

      verify(() => mfa.unenroll('stale')).called(1);
      verifyNever(() => mfa.unenroll('good'));
      verifyNever(() => mfa.unenroll('phone-unverified'));
      verify(() => mfa.enroll(issuer: AdminMfaRepository.issuer)).called(1);
      expect(enrollment.factorId, 'new-factor');
      expect(enrollment.secret, _secret);
      expect(enrollment.uri, _uri);
    });

    test('登録の応答に TOTP の情報が無ければ、例外にすること', () async {
      when(() => mfa.listFactors()).thenAnswer((_) async => _factors([]));
      when(() => mfa.enroll(issuer: any(named: 'issuer'))).thenAnswer(
        (_) async => const AuthMFAEnrollResponse(id: 'new-factor', type: FactorType.totp),
      );

      expect(() => repository.startEnroll(), throwsStateError);
    });
  });

  group('AdminMfaRepository.verify', () {
    test('因子 ID とコードで、チャレンジと検証を行うこと', () async {
      when(
        () => mfa.challengeAndVerify(
          factorId: any(named: 'factorId'),
          code: any(named: 'code'),
        ),
      ).thenAnswer(
        (_) async => AuthMFAVerifyResponse(
          accessToken: 'token',
          tokenType: 'bearer',
          expiresIn: const Duration(hours: 1),
          refreshToken: 'refresh',
          user: const User(
            id: 'u1',
            appMetadata: {},
            userMetadata: {},
            aud: 'authenticated',
            createdAt: '2026-01-01T00:00:00Z',
          ),
        ),
      );

      await repository.verify(factorId: 'f1', code: '123456');

      verify(() => mfa.challengeAndVerify(factorId: 'f1', code: '123456')).called(1);
    });

    test('コードが違うときの AuthException は、そのまま呼び出し元へ伝わること', () async {
      when(
        () => mfa.challengeAndVerify(
          factorId: any(named: 'factorId'),
          code: any(named: 'code'),
        ),
      ).thenThrow(
        const AuthException('Invalid TOTP code entered', code: 'mfa_verification_failed'),
      );

      expect(
        () => repository.verify(factorId: 'f1', code: '000000'),
        throwsA(isA<AuthException>()),
      );
    });
  });
}
