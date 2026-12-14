import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

// 層をまたぐ import の逆流を防ぐ（#1326）。
//
// 失敗したら、import の向きを直す。
// - 下位の層が画面の型・定数を使いたい → 型・定数のほうを下位の層（core/models・constants・shared）へ移す
// - 画面が Repository を使いたい → Service を作り、Provider（service_providers.dart）から使う
// 設計: .steering/20261212-1326-layer-import-lint.md

/// `screens` を import してはいけない層（`lib/` 直下のディレクトリ名）。
///
/// 画面は最上位に近い層。下位の層が画面を知ると、画面を直すたびに下位の層も巻き込まれる。
const Set<String> _lowerLayers = <String>{
  'constants',
  'core',
  'data',
  'services',
  'provider',
  'utils',
  'shared',
};

/// `screens` が直接 import してはいけない層。`provider` 経由にする。
const Set<String> _hiddenFromScreens = <String>{'data'};

/// 既に存在する違反（`import 元 -> import 先`）。直したら消す。**新しい違反は足さない。**
const Set<String> _knownViolations = <String>{};

/// `lib/` 直下のディレクトリ名。`lib/main.dart` のような直下のファイルは null。
String? _layerOf(String libRelativePath) {
  final parts = p.posix.split(libRelativePath);
  return parts.length > 1 ? parts.first : null;
}

/// `lib/` 内の import / export を、`lib/` からの相対パスで返す（パッケージ外は除く）。
Map<String, List<String>> _libImports() {
  final result = <String, List<String>>{};
  final directive = RegExp(r"^(?:import|export)\s+'([^']+)'", multiLine: true);
  for (final entity in Directory('lib').listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.dart')) {
      continue;
    }
    final from = p.posix.relative(entity.path.replaceAll(r'\', '/'), from: 'lib');
    final targets = <String>[];
    for (final m in directive.allMatches(entity.readAsStringSync())) {
      final uri = m.group(1)!;
      if (uri.startsWith('package:testingapp/')) {
        targets.add(uri.substring('package:testingapp/'.length));
      } else if (uri.startsWith('.')) {
        targets.add(p.posix.normalize(p.posix.join(p.posix.dirname(from), uri)));
      }
    }
    result[from] = targets;
  }
  return result;
}

Set<String> _violations() {
  final found = <String>{};
  _libImports().forEach((from, targets) {
    final fromLayer = _layerOf(from);
    for (final to in targets) {
      final toLayer = _layerOf(to);
      final toScreens = toLayer == 'screens' && _lowerLayers.contains(fromLayer);
      final toHidden = fromLayer == 'screens' && _hiddenFromScreens.contains(toLayer);
      if (toScreens || toHidden) {
        found.add('lib/$from -> lib/$to');
      }
    }
  });
  return found;
}

void main() {
  final violations = _violations();

  test('下位の層は screens を、screens は data を、直接 import しないこと', () {
    final added = violations.difference(_knownViolations).toList()..sort();

    expect(added, isEmpty, reason: '層の向きを守ってください。screens → data は Service（provider 経由）にします');
  });

  test('既知の違反の一覧に、直した違反が残っていないこと', () {
    final fixed = _knownViolations.difference(violations).toList()..sort();

    expect(fixed, isEmpty, reason: '直したものは _knownViolations から消してください');
  });
}
