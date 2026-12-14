import 'package:flutter/material.dart';
import 'package:phosphoricons_flutter/phosphoricons_flutter.dart';

/// タブバーに表示するアイコンを定数化
class BottomNavbarIcons {
  static final labelList = <String>['Home', 'Pay', 'Stores', 'Order', 'Gift'];

  static final iconActiveList = <IconData>[
    PhosphorIconsFill.star,
    PhosphorIconsFill.creditCard,
    PhosphorIconsFill.storefront,
    PhosphorIconsFill.coffee,
    PhosphorIconsFill.gift,
  ];

  static final iconList = <IconData>[
    PhosphorIconsThin.star,
    PhosphorIconsThin.creditCard,
    PhosphorIconsThin.storefront,
    PhosphorIconsThin.coffee,
    PhosphorIconsThin.gift,
  ];
}
