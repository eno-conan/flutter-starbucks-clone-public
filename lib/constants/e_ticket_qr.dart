import 'package:flutter/painting.dart';

/// e チケットの QR に入れる値を作る（設計書 0015 の 3.4）。
///
/// 「誰の、どの e チケットか」を識別できる情報だけを入れる。署名と有効時間は、今回は付けない。
/// 先頭の `eticket:v1` は種別とバージョン。将来、署名つきなどに形式を変えるときに、
/// 読み取り側が見分けられるようにする。
String buildETicketQrData({required String userId, required int userTicketId}) =>
    'eticket:v1:$userId:$userTicketId';

/// e チケットの QR の大きさ（`QrImageView.size`）。
///
/// 支払い用 QR（`QRCodeWidget`、size 100）の縦・横とも 7 割（開発者の決定）。
/// 小さくするほど読み取れなくなるため、実機のスキャナーで確かめてから確定する。
const double eTicketQrSize = 70;

/// e チケットの QR の余白（`QrImageView.padding`）。
///
/// 支払い用 QR の既定の余白（10）を、大きさの比（7 割）に合わせた値。
/// 余白は、読み取りに必要な白い枠なので、削らない。
const EdgeInsets eTicketQrPadding = EdgeInsets.all(7);
