import 'dart:convert';

final RegExp _hexColor = RegExp(r'^#([0-9a-fA-F]{6})([0-9a-fA-F]{2})?$');
final RegExp _pxValue = RegExp(r'^(-?\d+(?:\.\d+)?)px$');

/// `design/tokens.json`（DTCG 形式）から `lib/constants/design_tokens.g.dart` の中身を生成する。
///
/// 出力するのは `color`（HEX）と `px` の `dimension` のみ。
/// `fontFamily` / `shadow` / `em` 単位の値は Dart の定数にしづらいため出力しない。
/// 移行用の対応表である最上位の `legacy` グループも出力しない。
String generateDesignTokens(String tokensJson) {
  final Object? decoded = jsonDecode(tokensJson);
  if (decoded is! Map<String, Object?>) {
    throw const FormatException('tokens.json の最上位はオブジェクトである必要があります');
  }

  final Map<String, Map<String, Object?>> tokens = <String, Map<String, Object?>>{};
  _collect(decoded, const <String>[], null, tokens);

  final StringBuffer out = StringBuffer()
    ..writeln('// GENERATED CODE - DO NOT MODIFY BY HAND.')
    ..writeln('// Source: design/tokens.json')
    ..writeln('// Regenerate: dart run tool/gen_design_tokens.dart')
    ..writeln()
    ..writeln("import 'package:flutter/material.dart';")
    ..writeln()
    ..writeln('/// デザイントークン。値を変えるときは `design/tokens.json` を編集して再生成する。')
    ..writeln('abstract final class DesignTokens {');

  bool first = true;
  for (final MapEntry<String, Map<String, Object?>> entry in tokens.entries) {
    final String path = entry.key;
    final Map<String, Object?> token = entry.value;
    final String? type = token[r'$type'] as String?;
    final Object? raw = _resolve(tokens, path, 0);

    final String? declaration = switch (type) {
      'color' => 'static const Color ${_dartName(path)} = Color(${_colorLiteral(path, raw)});',
      'dimension' => _dimensionDeclaration(path, raw),
      _ => null,
    };
    if (declaration == null) {
      continue;
    }

    if (!first) {
      out.writeln();
    }
    first = false;

    final Object? description = token[r'$description'];
    out
      ..writeln('  /// `$path`${description is String ? ' — $description' : ''}')
      ..writeln('  $declaration');
  }

  out.writeln('}');
  return out.toString();
}

/// ツリーを辿って、`$value` を持つトークンを `a.b.c` 形式のパスで集める。
/// `$type` は親グループから継承する。
void _collect(
  Map<String, Object?> node,
  List<String> path,
  String? inheritedType,
  Map<String, Map<String, Object?>> out,
) {
  for (final MapEntry<String, Object?> entry in node.entries) {
    final String key = entry.key;
    final Object? value = entry.value;
    if (key.startsWith(r'$') || value is! Map<String, Object?>) {
      continue;
    }
    if (path.isEmpty && key == 'legacy') {
      continue;
    }

    final List<String> childPath = <String>[...path, key];
    final String? type = (value[r'$type'] as String?) ?? inheritedType;

    if (value.containsKey(r'$value')) {
      out[childPath.join('.')] = <String, Object?>{...value, r'$type': type};
    } else {
      _collect(value, childPath, type, out);
    }
  }
}

/// `{color.brand.x}` 形式の参照を辿り、最終的な値を返す。
Object? _resolve(Map<String, Map<String, Object?>> tokens, String path, int depth) {
  if (depth > 16) {
    throw FormatException('トークン参照が循環しているか深すぎます: $path');
  }
  final Map<String, Object?>? token = tokens[path];
  if (token == null) {
    throw FormatException('参照先のトークンが見つかりません: $path');
  }
  final Object? value = token[r'$value'];
  if (value is String && value.startsWith('{') && value.endsWith('}')) {
    return _resolve(tokens, value.substring(1, value.length - 1), depth + 1);
  }
  return value;
}

/// `color.brand.starbucksGreen` → `colorBrandStarbucksGreen`
String _dartName(String path) {
  final List<String> parts = path.split('.');
  final String rest = parts.skip(1).map((String p) => p[0].toUpperCase() + p.substring(1)).join();
  return parts.first + rest;
}

/// `#RRGGBB` → `0xFFRRGGBB`、`#RRGGBBAA` → `0xAARRGGBB`
String _colorLiteral(String path, Object? raw) {
  final RegExpMatch? match = raw is String ? _hexColor.firstMatch(raw) : null;
  if (match == null) {
    throw FormatException('色は #RRGGBB または #RRGGBBAA で指定してください: $path = $raw');
  }
  final String rgb = match.group(1)!.toUpperCase();
  final String alpha = (match.group(2) ?? 'FF').toUpperCase();
  return '0x$alpha$rgb';
}

/// `12px` → `static const double ... = 12.0;`。px 以外の単位は出力しない。
String? _dimensionDeclaration(String path, Object? raw) {
  final RegExpMatch? match = raw is String ? _pxValue.firstMatch(raw) : null;
  if (match == null) {
    return null;
  }
  final double number = double.parse(match.group(1)!);
  return 'static const double ${_dartName(path)} = $number;';
}
