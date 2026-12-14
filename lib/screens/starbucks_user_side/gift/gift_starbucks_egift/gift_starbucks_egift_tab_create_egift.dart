import 'package:flutter/material.dart';
import '../../../../constants/design_tokens.g.dart';
import '../../../../shared/widgets/texts/my_custom_text.dart';

class TileContent {
  TileContent(this.imagePath, this.mainLabel, this.subLabel, this.url);
  final String imagePath;
  final String mainLabel;
  final String subLabel;
  final String url;
}

final tileContentList = <TileContent>[
  TileContent('assets/starbucks/png/egift_drink.png', '気軽にドリンクを贈りたい', '¥500 ~ ¥800', ''),
  TileContent('assets/starbucks/png/egift_drink_and_food.png', 'ドリンク&フードを贈りたい', '¥1,000 ~ ', ''),
  TileContent('assets/starbucks/png/egift_drink.png', '毎日使えるチケットセット', '¥1,500 ~ ¥21,000', ''),
  TileContent('assets/starbucks/png/egift_drink.png', 'みんなでつくる寄せ書き', '¥500 ~ ', ''),
];

/// タブ：eGiftを作る
class GiftEgiftTabCreateEgift extends StatelessWidget {
  const GiftEgiftTabCreateEgift({super.key});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: DesignTokens.colorSemanticBackgroundSubtle,
      // 画面の高さが足りないときや文字が大きいときも、はみ出さずにスクロールできるようにする
      child: ListView.builder(
        padding: const EdgeInsets.only(top: 100),
        itemCount: 4,
        physics: const ClampingScrollPhysics(), // 余計な伸びを防ぐ
        itemBuilder: (BuildContext context, int index) {
          return EachMenuTile(
            imgPath: tileContentList[index].imagePath,
            text: tileContentList[index].mainLabel,
            subText: tileContentList[index].subLabel,
          );
        },
      ),
    );
  }
}

///各メニュー
class EachMenuTile extends StatelessWidget {
  const EachMenuTile({super.key, required this.imgPath, required this.text, required this.subText});
  final String imgPath;
  final String text;
  final String subText;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: .center,
      children: [
        InkWell(
          onTap: () {},
          child: Container(
            height: 100,
            padding: const EdgeInsets.symmetric(horizontal: 15),
            width: double.infinity,
            decoration: BoxDecoration(
              color: Colors.white,
              border: Border.symmetric(
                horizontal: BorderSide(
                  color: DesignTokens.colorSemanticBorderDefault, // 枠線の色
                  width: 0.25,
                ),
              ),
            ),
            child: Row(
              spacing: 15,
              mainAxisAlignment: .center,
              children: [
                ClipOval(
                  child: Image(
                    width: 70,
                    height: 70,
                    fit: BoxFit.fill,
                    // TODO:ネットワークからの取得に変更
                    image: AssetImage(imgPath),
                  ),
                ),
                Expanded(
                  child: Column(
                    crossAxisAlignment: .start,
                    mainAxisAlignment: .center,
                    children: [
                      MyCustomText(
                        text: subText,
                        textColor: DesignTokens.colorSemanticTextMuted,
                        fontSize: 14,
                        softwrap: true,
                      ),
                      MyCustomText(
                        text: text,
                        fontWeight: FontWeight.bold,
                        textColor: Colors.black,
                        fontSize: 16,
                        softwrap: true,
                      ),
                    ],
                  ),
                ),
                const Column(
                  mainAxisAlignment: .center,
                  children: [Icon(Icons.arrow_forward_ios_rounded, size: 16)],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
