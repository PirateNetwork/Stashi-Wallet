import 'package:material_ui/material_ui.dart';

import '../../core/i18n/arb_text_localizer.dart';
import 'default_palette.dart';
import 'pirate_gold_palette.dart';
import 'onyx_palette.dart';
import 'wallet_palette.dart';

/// A bundled, reviewed theme. IDs are persisted; never rename an existing ID.
@immutable
class WalletTheme {
  const WalletTheme({
    required this.id,
    required this.nameBuilder,
    required this.descriptionBuilder,
    required this.light,
    required this.dark,
  });

  final String id;
  final String Function() nameBuilder;
  String get name => nameBuilder();
  final String Function() descriptionBuilder;
  String get description => descriptionBuilder();
  final WalletPalette light;
  final WalletPalette dark;

  WalletPalette palette(Brightness brightness) =>
      brightness == Brightness.light ? light : dark;
}

/// Add reviewed theme definitions here. Settings discovers them automatically.
class WalletThemes {
  WalletThemes._();

  static final onyxTheme = WalletTheme(
    id: 'onyx',
    nameBuilder: () => 'Onyx',
    descriptionBuilder: () => 'Warm charcoal, soft sage and quiet clarity'.tr,
    light: onyxLightPalette,
    dark: onyxDarkPalette,
  );

  static final defaultTheme = WalletTheme(
    // Keep the original storage ID so an explicit saved choice survives upgrades.
    id: 'default',
    nameBuilder: () => 'Classic'.tr,
    descriptionBuilder: () => 'The original Stashi blue'.tr,
    light: defaultLightPalette,
    dark: defaultDarkPalette,
  );

  static final pirateGoldTheme = WalletTheme(
    id: 'pirate-gold',
    nameBuilder: () => 'Pirate Gold'.tr,
    descriptionBuilder: () => 'Warm gold and dark treasure-inspired tones'.tr,
    light: pirateGoldLightPalette,
    dark: pirateGoldDarkPalette,
  );

  static final List<WalletTheme> all = List.unmodifiable([
    onyxTheme,
    defaultTheme,
    pirateGoldTheme,
  ]);

  /// Legacy IDs remain stable. New or unknown styles use Stashi's current style.
  static WalletTheme resolve(String? id, {Iterable<WalletTheme>? themes}) =>
      (themes ?? all).firstWhere(
        (theme) => theme.id == id,
        orElse: () => onyxTheme,
      );
}
