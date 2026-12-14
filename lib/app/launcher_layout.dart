import 'package:flutter/material.dart';

import '../constants/design_tokens.g.dart';
import '../shared/widgets/texts/my_custom_text.dart';
import 'launcher_items.dart';

/// ランチャー画面の項目の並べ方。
///
/// 項目が 2 つ以上なら、画面全体を斜めの線で上下に分ける（上が先頭、下が 2 番目）。
/// 領域を 1 回タップすると、その側が広がってから [onSelect] を呼ぶ。広がる動きは遷移前の演出。
/// 項目が 1 つ（店舗アカウント）なら、画面いっぱいに 1 つだけ出す。
class LauncherLayout extends StatelessWidget {
  const LauncherLayout({super.key, required this.items, required this.onSelect});

  final List<LauncherItem> items;

  /// 領域が広がり終わったあとに呼ぶ。遷移はここで行う。
  final void Function(LauncherItem item) onSelect;

  @override
  Widget build(BuildContext context) {
    assert(items.isNotEmpty, 'ランチャー画面の項目が空です');
    if (items.length == 1) {
      return _SinglePanel(item: items.first, onSelect: onSelect);
    }
    return _DiagonalPanels(upper: items[0], lower: items[1], onSelect: onSelect);
  }
}

/// 領域の見た目の組み合わせ（上は薄い緑、下は濃い緑）
enum _PanelStyle {
  upper(
    background: DesignTokens.colorBrandGreenLight,
    foreground: DesignTokens.colorSemanticTextPrimary,
  ),
  lower(
    background: DesignTokens.colorBrandHouseGreen,
    foreground: DesignTokens.colorSemanticTextOnInverse,
  );

  const _PanelStyle({required this.background, required this.foreground});
  final Color background;
  final Color foreground;
}

/// 項目が 1 つのときの、画面いっぱいの領域
class _SinglePanel extends StatelessWidget {
  const _SinglePanel({required this.item, required this.onSelect});
  final LauncherItem item;
  final void Function(LauncherItem item) onSelect;

  @override
  Widget build(BuildContext context) {
    return _PanelButton(
      item: item,
      style: _PanelStyle.lower,
      alignBottom: true,
      contentOpacity: 1,
      onTap: () => onSelect(item),
    );
  }
}

/// 斜めに分けた 2 つの領域
class _DiagonalPanels extends StatefulWidget {
  const _DiagonalPanels({required this.upper, required this.lower, required this.onSelect});
  final LauncherItem upper;
  final LauncherItem lower;
  final void Function(LauncherItem item) onSelect;

  @override
  State<_DiagonalPanels> createState() => _DiagonalPanelsState();
}

class _DiagonalPanelsState extends State<_DiagonalPanels> with SingleTickerProviderStateMixin {
  // 境目の位置。画面の高さに対する割合で、左端と右端の値（左が低く、右が高い斜め）
  static const _restLeft = 0.58;
  static const _restRight = 0.42;
  // 上の領域を選んだとき（境目が下がる）
  static const _upperLeft = 0.80;
  static const _upperRight = 0.64;
  // 下の領域を選んだとき（境目が上がる）
  static const _lowerLeft = 0.36;
  static const _lowerRight = 0.20;

  static const _expandDuration = Duration(milliseconds: 450);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _expandDuration,
  );
  LauncherItem? _selected;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _select(LauncherItem item) async {
    // 広がっている間の連打は無視する（二重に遷移しない）
    if (_selected != null) {
      return;
    }
    setState(() => _selected = item);
    // 「視差効果を減らす」設定のときは、動かさずに遷移する
    if (!MediaQuery.disableAnimationsOf(context)) {
      await _controller.forward();
    }
    if (!mounted) {
      return;
    }
    widget.onSelect(item);
    // ログイン画面を push した場合など、ランチャー画面が残るときは、戻ったときのために元に戻す
    _controller.value = 0;
    setState(() => _selected = null);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final t = Curves.easeOutCubic.transform(_controller.value);
        final selectedUpper = _selected == widget.upper;
        final targetLeft = selectedUpper ? _upperLeft : _lowerLeft;
        final targetRight = selectedUpper ? _upperRight : _lowerRight;
        final left = _selected == null ? _restLeft : _restLeft + (targetLeft - _restLeft) * t;
        final right = _selected == null ? _restRight : _restRight + (targetRight - _restRight) * t;
        final upperOpacity = _selected == null || selectedUpper ? 1.0 : 1 - t;
        final lowerOpacity = _selected == null || !selectedUpper ? 1.0 : 1 - t;
        return Stack(
          fit: StackFit.expand,
          children: [
            ClipPath(
              clipper: _DiagonalClipper(left: left, right: right, isUpper: false),
              child: _PanelButton(
                item: widget.lower,
                style: _PanelStyle.lower,
                alignBottom: true,
                contentOpacity: lowerOpacity,
                affordanceOpacity: 1 - t,
                onTap: () => _select(widget.lower),
              ),
            ),
            ClipPath(
              clipper: _DiagonalClipper(left: left, right: right, isUpper: true),
              child: _PanelButton(
                item: widget.upper,
                style: _PanelStyle.upper,
                alignBottom: false,
                contentOpacity: upperOpacity,
                affordanceOpacity: 1 - t,
                onTap: () => _select(widget.upper),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 斜めの境目で、上側または下側だけを残す。タップの当たり判定も、残した範囲に限られる。
class _DiagonalClipper extends CustomClipper<Path> {
  const _DiagonalClipper({required this.left, required this.right, required this.isUpper});
  final double left;
  final double right;
  final bool isUpper;

  @override
  Path getClip(Size size) {
    final leftY = size.height * left;
    final rightY = size.height * right;
    final path = Path();
    if (isUpper) {
      path
        ..moveTo(0, 0)
        ..lineTo(size.width, 0)
        ..lineTo(size.width, rightY)
        ..lineTo(0, leftY);
    } else {
      path
        ..moveTo(0, leftY)
        ..lineTo(size.width, rightY)
        ..lineTo(size.width, size.height)
        ..lineTo(0, size.height);
    }
    return path..close();
  }

  @override
  bool shouldReclip(_DiagonalClipper oldClipper) =>
      oldClipper.left != left || oldClipper.right != right || oldClipper.isUpper != isUpper;
}

/// 1 つの領域。全体がタップできる。
class _PanelButton extends StatelessWidget {
  const _PanelButton({
    required this.item,
    required this.style,
    required this.alignBottom,
    required this.contentOpacity,
    required this.onTap,
    this.affordanceOpacity = 1,
  });
  final LauncherItem item;
  final _PanelStyle style;

  /// 文字を下に寄せるか（下の領域は下寄せ、上の領域は上寄せ）
  final bool alignBottom;

  /// 選ばれなかった側の文字を薄くしていくための値
  final double contentOpacity;

  /// 「押せる」ことを示す矢印の濃さ。広がるにつれて消す。
  final double affordanceOpacity;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: item.label,
      excludeSemantics: true,
      child: Material(
        color: style.background,
        child: InkWell(
          key: Key('launcher_item_${item.routeName}'),
          onTap: onTap,
          splashColor: style.foreground.withValues(alpha: 0.12),
          child: Stack(
            fit: StackFit.expand,
            children: [
              _InitialLetter(
                initial: item.initial,
                color: style.foreground,
                alignBottom: alignBottom,
              ),
              Opacity(
                opacity: contentOpacity,
                child: SafeArea(
                  top: !alignBottom,
                  bottom: alignBottom,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(24, 24, 24, 24),
                    child: Column(
                      mainAxisAlignment: alignBottom
                          ? MainAxisAlignment.end
                          : MainAxisAlignment.start,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MyCustomText(
                          text: item.tag,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          textColor: style.foreground,
                          useEnglishFont: true,
                        ),
                        const SizedBox(height: 6),
                        MyCustomText(
                          text: item.label,
                          fontSize: 34,
                          fontWeight: FontWeight.w800,
                          textColor: style.foreground,
                          softwrap: true,
                          useEnglishFont: true,
                        ),
                        const SizedBox(height: 6),
                        MyCustomText(
                          text: item.description,
                          fontSize: DesignTokens.typographyFontSizeSmall,
                          textColor: style.foreground,
                          softwrap: true,
                        ),
                        const SizedBox(height: 14),
                        Opacity(
                          opacity: 0.7 * affordanceOpacity,
                          child: _ArrowBadge(color: style.foreground),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 背景に薄く敷く大きな 1 文字（装飾）
class _InitialLetter extends StatelessWidget {
  const _InitialLetter({required this.initial, required this.color, required this.alignBottom});
  final String initial;
  final Color color;
  final bool alignBottom;

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: alignBottom ? Alignment.bottomRight : Alignment.topRight,
      child: Opacity(
        opacity: 0.1,
        child: Transform.translate(
          offset: Offset(8, alignBottom ? 24 : -18),
          child: ExcludeSemantics(
            child: Text(
              initial,
              style: TextStyle(fontSize: 180, fontWeight: FontWeight.w900, height: 1, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「押せる」ことを、文字を使わずに伝える小さな矢印の丸
class _ArrowBadge extends StatelessWidget {
  const _ArrowBadge({required this.color});
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: color, width: 1.5),
      ),
      child: Icon(Icons.chevron_right, size: 22, color: color),
    );
  }
}
