import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/src/design_tokens_generator.dart';

const String _sample = '''
{
  "color": {
    "\$type": "color",
    "brand": {
      "green": { "\$value": "#00754A", "\$description": "主要" },
      "overlay": { "\$value": "#00000014" }
    },
    "semantic": {
      "primary": { "\$value": "{color.brand.green}" }
    }
  },
  "radius": {
    "\$type": "dimension",
    "pill": { "\$value": "9999px" },
    "card": { "\$value": "12px" }
  },
  "typography": {
    "letterSpacing": { "\$type": "dimension", "tight": { "\$value": "-0.01em" } },
    "fontFamily": { "\$type": "fontFamily", "primary": { "\$value": ["SoDo Sans"] } }
  },
  "legacy": {
    "\$type": "color",
    "greenButton": { "\$value": "#00AA5E" }
  }
}
''';

void main() {
  group('generateDesignTokens', () {
    test('HEX の色を Color リテラルにする（アルファは先頭）', () {
      final String out = generateDesignTokens(_sample);

      expect(out, contains('static const Color colorBrandGreen = Color(0xFF00754A);'));
      expect(out, contains('static const Color colorBrandOverlay = Color(0x14000000);'));
    });

    test('参照を解決する', () {
      final String out = generateDesignTokens(_sample);

      expect(out, contains('static const Color colorSemanticPrimary = Color(0xFF00754A);'));
    });

    test('px の dimension を double にする', () {
      final String out = generateDesignTokens(_sample);

      expect(out, contains('static const double radiusPill = 9999.0;'));
      expect(out, contains('static const double radiusCard = 12.0;'));
    });

    test('px 以外・fontFamily・legacy は出力しない', () {
      final String out = generateDesignTokens(_sample);

      expect(out, isNot(contains('letterSpacing')));
      expect(out, isNot(contains('typographyFontFamily')));
      expect(out, isNot(contains('legacy')));
      expect(out, isNot(contains('00AA5E')));
    });

    test('description をドキュメントコメントに出す', () {
      final String out = generateDesignTokens(_sample);

      expect(out, contains('/// `color.brand.green` — 主要'));
    });

    test('存在しない参照は FormatException', () {
      const String json = '{"color": {"\$type": "color", "a": {"\$value": "{color.nope}"}}}';

      expect(() => generateDesignTokens(json), throwsFormatException);
    });

    test('不正な HEX は FormatException', () {
      const String json = '{"color": {"\$type": "color", "a": {"\$value": "red"}}}';

      expect(() => generateDesignTokens(json), throwsFormatException);
    });
  });

  test('コミット済みの design_tokens.g.dart が tokens.json と一致する', () {
    final File tokens = File('design/tokens.json');
    final File generated = File('lib/constants/design_tokens.g.dart');

    expect(
      generated.readAsStringSync(),
      generateDesignTokens(tokens.readAsStringSync()),
      reason: '`dart run tool/gen_design_tokens.dart` で再生成してください',
    );
  });
}
