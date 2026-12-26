import 'package:flutter/material.dart';

import '../theme/dbdeck_theme.dart';

/// Official DBDeck brand mark (transparent Isometric Deck of Data Cards)
/// that floats cleanly over both Light and Dark surfaces without a white box.
class DbDeckLogo extends StatelessWidget {
  const DbDeckLogo({
    super.key,
    this.size = 30,
    this.borderRadius = 0,
  });

  final double size;
  final double borderRadius;

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    return SizedBox(
      width: size,
      height: size,
      child: Image.asset(
        'assets/icon/dbdeck_mark.png',
        width: size,
        height: size,
        fit: BoxFit.contain,
        filterQuality: FilterQuality.medium,
        errorBuilder:
            (_, __, ___) => Icon(
              Icons.layers_rounded,
              size: size * 0.72,
              color: c.accent,
            ),
      ),
    );
  }
}
