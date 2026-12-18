import 'dart:ui';
import 'package:flutter/material.dart';

// ============================================================================
// SEMANTIC DESIGN TOKENS
// Central design system contract identical to the Windows application.
// ============================================================================
class BesideTokens {
  final Color background;
  final Color sidebar;
  final Color card;
  final Color tile;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Color accent;
  final Color accentSoft; // The 15 percent tint
  final Color selectedItem;
  final Color glassFill;
  final Color glassBorder;
  final Color shadow;

  // Dedicated Semantic Tokens (eliminating all widget-level isDark ternaries)
  final Color buttonPrimary;
  final Color buttonPrimaryForeground;
  final Color actionLink;
  final Color selectedItemText;
  final Color selectedItemBorder;
  final Color directionOutgoing;
  final Color directionIncoming;
  final Color codeGlow;
  final Color storeBorder;
  final Color trustedBorder;
  final Color pendingBorder;
  final Color folderCardBorder;
  final Color logoColor;
  final Color shadowLight;
  final Color shadowMedium;
  final Color shadowHeavy;
  final Color hoverFill;

  const BesideTokens({
    required this.background,
    required this.sidebar,
    required this.card,
    required this.tile,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.accent,
    required this.accentSoft,
    required this.selectedItem,
    required this.glassFill,
    required this.glassBorder,
    required this.shadow,
    required this.buttonPrimary,
    required this.buttonPrimaryForeground,
    required this.actionLink,
    required this.selectedItemText,
    required this.selectedItemBorder,
    required this.directionOutgoing,
    required this.directionIncoming,
    required this.codeGlow,
    required this.storeBorder,
    required this.trustedBorder,
    required this.pendingBorder,
    required this.folderCardBorder,
    required this.logoColor,
    required this.shadowLight,
    required this.shadowMedium,
    required this.shadowHeavy,
    required this.hoverFill,
  });

  // Spacing Scale
  static const double space2 = 2.0;
  static const double space4 = 4.0;
  static const double space6 = 6.0;
  static const double space8 = 8.0;
  static const double space10 = 10.0;
  static const double space12 = 12.0;
  static const double space14 = 14.0;
  static const double space16 = 16.0;
  static const double space20 = 20.0;
  static const double space24 = 24.0;
  static const double space28 = 28.0;
  static const double space32 = 32.0;
  static const double space40 = 40.0;

  // Border Radius Scale
  static const double radiusXs = 8.0;
  static const double radiusSm = 10.0;
  static const double radiusMd = 12.0;
  static const double radiusLg = 16.0;
  static const double radiusXl = 20.0;
  static const double radius2xl = 24.0;
  static const double radiusPill = 999.0;

  // Animation Durations
  static const Duration fast = Duration(milliseconds: 140);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 340);
}

// ============================================================================
// LIGHT PALETTE (REFINED COOL-NEUTRAL DESIGN SYSTEM)
// ============================================================================
class BesideLightPalette {
  const BesideLightPalette._();

  static const Color background = Color(0xFFF4F7FB);
  static const Color header = Color(0xFFFFFFFF);
  static const Color sidebar = Color(0xFFF0F4F8);
  static const Color card = Color(0xFFFFFFFF);
  static const Color tile = Color(0xFFF1F5F9);
  static const Color textPrimary = Color(0xFF172033);
  static const Color textSecondary = Color(0xFF64748B);
  static const Color border = Color(0xFFDCE4ED);
  static const Color accent = Color(0xFF0D9488);
  static const Color accentSoft = Color(0xFFE6F4F1); // Cool ~12% teal tint
  static const Color selectedItem = Color(0xFFE2E8F0); // surfaceHighlight
  static const Color glassFill = Color(0xFFFFFFFF);
  static const Color glassBorder = Color(0xFFDCE4ED);
  static const Color shadow = Color(0x0F0F172A);

  // Extended / Legacy properties mapped to cool-neutral Light mode tokens
  static const Color canvas = background;
  static const Color surface = Color(0xFFFFFFFF);
  static const Color surfaceRaised = Color(0xFFF1F5F9);
  static const Color surfaceHighlight = Color(0xFFE2E8F0);
  static const Color surfaceOverlay = surfaceHighlight;
  static const Color surfaceInput = Color(0xFFF1F5F9);
  static const Color sidebarBg = sidebar;
  static const Color borderSubtle = Color(0xFFE2E8F0);
  static const Color borderGlow = Color(0xFF0D9488);
  static const Color textMuted = Color(0xFF94A3B8);
  static const Color teal = Color(0xFF0D9488);
  static const Color tealDeep = Color(0xFF0F766E);
  static const Color tealSoft = Color(0xFFE6F4F1);
  static const Color tealSubtle = tealSoft;
  static const Color tealGlow = Color(0x2E0D9488);
  static const Color accentHover = Color(0xFF0F766E);
  static const Color accentForeground = Color(0xFFFFFFFF);
  static const Color verified = Color(0xFF059669);
  static const Color verifiedBg = Color(0xFFE6F5EF);
  static const Color amber = Color(0xFFD97706);
  static const Color amberBg = Color(0xFFFEF3C7);
  static const Color danger = Color(0xFFDC2626);
  static const Color dangerBg = Color(0xFFFEE2E2);
  static const Color indigo = Color(0xFF0284C7);
  static const Color indigoBg = Color(0xFFE0F2FE);
  static const Color purple = Color(0xFF7C3AED);
  static const Color purpleBg = Color(0xFFEDE9FE);
  static const Color coral = Color(0xFFDC2626);
  static const Color coralHover = Color(0xFFB91C1C);
  static const Color coralSubtle = Color(0xFFFEE2E2);

  static const LinearGradient heroGradient = LinearGradient(
    colors: [Color(0xFF0D9488), Color(0xFF0F766E), Color(0xFF115E59)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const LinearGradient cardGradient = LinearGradient(
    colors: [Color(0xFFFFFFFF), Color(0xFFFFFFFF)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const List<LinearGradient> avatarGradients = [
    LinearGradient(
      colors: [Color(0xFF0D9488), Color(0xFF0F766E)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFF0284C7), Color(0xFF0369A1)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFF6366F1), Color(0xFF4F46E5)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFF059669), Color(0xFF047857)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
  ];

  static const Color buttonPrimary = Color(0xFF0D9488);
  static const Color buttonPrimaryForeground = Color(0xFFFFFFFF);
  static const Color buttonPrimaryFg = buttonPrimaryForeground;
  static const Color actionLink = Color(0xFF0D9488);
  static const Color selectedItemText = Color(0xFF172033);
  static const Color selectedItemBorder = Color(0xFFCBD5E1);
  static const Color directionOutgoing = Color(0xFF0284C7);
  static const Color directionIncoming = Color(0xFF059669);
  static const Color codeGlow = Colors.transparent;
  static const Color storeBorder = Color(0xFFDCE4ED);
  static const Color trustedBorder = Color(0x66059669);
  static const Color pendingBorder = Color(0x66D97706);
  static const Color folderCardBorder = Color(0x4D0D9488);
  static const Color logoColor = Color(0xFF172033);
  static const Color shadowLight = Color(0x0A0F172A);
  static const Color shadowMedium = Color(0x120F172A);
  static const Color shadowHeavy = Color(0x1A0F172A);
  static const Color hoverFill = Color(0x0A0F172A); // ~4% cool slate tint

  static const BesideTokens tokens = BesideTokens(
    background: background,
    sidebar: sidebar,
    card: card,
    tile: tile,
    textPrimary: textPrimary,
    textSecondary: textSecondary,
    border: border,
    accent: accent,
    accentSoft: accentSoft,
    selectedItem: selectedItem,
    glassFill: glassFill,
    glassBorder: glassBorder,
    shadow: shadow,
    buttonPrimary: buttonPrimary,
    buttonPrimaryForeground: buttonPrimaryForeground,
    actionLink: actionLink,
    selectedItemText: selectedItemText,
    selectedItemBorder: selectedItemBorder,
    directionOutgoing: directionOutgoing,
    directionIncoming: directionIncoming,
    codeGlow: codeGlow,
    storeBorder: storeBorder,
    trustedBorder: trustedBorder,
    pendingBorder: pendingBorder,
    folderCardBorder: folderCardBorder,
    logoColor: logoColor,
    shadowLight: shadowLight,
    shadowMedium: shadowMedium,
    shadowHeavy: shadowHeavy,
    hoverFill: hoverFill,
  );
}

// ============================================================================
// DARK PALETTE (IDENTICAL TO WINDOWS "PREMIUM DARK, MONOCHROME + GREEN ACCENT")
// Style: Premium dark, minimal, almost monochrome, with one green accent and a little glass.
// ============================================================================
class BesideDarkPalette {
  const BesideDarkPalette._();

  static const Color background = Color(0xFF0B0C0E); // Very dark near-black
  static const Color header = Color(0xFF0B0C0E);
  static const Color sidebar = Color(0xFF101114); // Sidebar and large panels
  static const Color card = Color(0xFF1C1D21); // Card background matching card.png (#1C1D21)
  static const Color tile = Color(0xFF282A2F); // Icon tiles / avatars matching card.png (#282A2F)
  static const Color textPrimary = Color(0xFFF2F3F5); // Off-white (never pure white)
  static const Color textSecondary = Color(0xFF8A8D96); // Mid-gray labels/paths/timestamps
  static const Color border = Color(0x12FFFFFF); // 1px, white at ~7% opacity
  static const Color accent = Color(0xFF38D39F); // Lighter, luminous mint-emerald green matching card.png (#38D39F)
  static const Color accentSoft = Color(0x2838D39F); // 15% emerald tint from card.png
  static const Color selectedItem = Color(0xFF1E2024); // Slightly lighter dark-gray fill with white text
  static const Color glassFill = Color(0x14FFFFFF); // Translucent lighter fill (white at 8%)
  static const Color glassBorder = Color(0x24FFFFFF); // Slightly brighter 1px border (white at 14%)
  static const Color shadow = Color(0x40000000); // Very soft, large, low-opacity shadow

  // Extended / Semantic mappings for dark mode
  static const Color canvas = background;
  static const Color surface = Color(0xFF1C1D21);
  static const Color surfaceRaised = Color(0xFF22242A);
  static const Color surfaceHighlight = Color(0xFF282A2F);
  static const Color surfaceOverlay = surfaceHighlight;
  static const Color surfaceInput = Color(0xFF141518);
  static const Color sidebarBg = sidebar;
  static const Color borderSubtle = Color(0x0FFFFFFF); // 1px white at 6% opacity
  static const Color borderGlow = Color(0x3338D39F); // Subtle green glow border
  static const Color textMuted = Color(0xFF7C7F88);
  static const Color teal = Color(0xFF38D39F); // Mapped to lighter mint-emerald accent
  static const Color tealDeep = Color(0xFF10B981);
  static const Color tealSoft = Color(0x2838D39F);
  static const Color tealSubtle = tealSoft;
  static const Color tealGlow = Color(0x3338D39F);
  static const Color accentHover = Color(0xFF10B981);
  static const Color accentForeground = Color(0xFF08090C); // Dark text on green/bright pills
  static const Color verified = Color(0xFF38D39F); // Lighter verified green from card.png
  static const Color verifiedBg = Color(0x2838D39F);
  static const Color amber = Color(0xFFEAB308);
  static const Color amberBg = Color(0x26EAB308);
  static const Color danger = Color(0xFFEF4444);
  static const Color dangerBg = Color(0x26EF4444);
  static const Color indigo = Color(0xFF8A8D96); // Restyled to monochrome secondary
  static const Color indigoBg = Color(0xFF22242A);
  static const Color purple = Color(0xFF8A8D96); // Restyled to monochrome secondary
  static const Color purpleBg = Color(0xFF22242A);
  static const Color coral = Color(0xFFEF4444);
  static const Color coralHover = Color(0xFFF87171);
  static const Color coralSubtle = Color(0x26EF4444);

  // Subtle top-to-bottom card gradient (few percent lighter at top)
  static const LinearGradient cardGradient = LinearGradient(
    colors: [Color(0xFF1F2025), Color(0xFF18191D)],
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
  );

  static const LinearGradient heroGradient = LinearGradient(
    colors: [Color(0xFF141518), Color(0xFF0F1013), Color(0xFF0B0C0E)],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );

  static const List<LinearGradient> avatarGradients = [
    LinearGradient(
      colors: [Color(0xFF272A32), Color(0xFF1C1E24)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFF22252C), Color(0xFF181A20)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFF2A2D35), Color(0xFF1E2026)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
    LinearGradient(
      colors: [Color(0xFF1E2622), Color(0xFF141C17)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ),
  ];

  static const Color buttonPrimary = Color(0xFFF2F3F5); // Off-white fill
  static const Color buttonPrimaryForeground = Color(0xFF0B0C0E); // Dark text for contrast
  static const Color buttonPrimaryFg = buttonPrimaryForeground;
  static const Color actionLink = Color(0xFF8A8D96); // Mid-gray action link
  static const Color selectedItemText = Color(0xFFFFFFFF);
  static const Color selectedItemBorder = Color(0x12FFFFFF);
  static const Color directionOutgoing = Color(0xFF8A8D96); // Monochrome secondary
  static const Color directionIncoming = Color(0xFF38D39F); // Green accent
  static const Color codeGlow = Color(0x33FFFFFF);
  static const Color storeBorder = Color(0x12FFFFFF);
  static const Color trustedBorder = Color(0x5938D39F); // 35% alpha green
  static const Color pendingBorder = Color(0x59EAB308); // 35% alpha amber
  static const Color folderCardBorder = Color(0x5938D39F); // 35% alpha green
  static const Color logoColor = Color(0xFFF7F5F0); // Warm light cream
  static const Color shadowLight = Color(0x40000000); // 25% black
  static const Color shadowMedium = Color(0x4D000000); // 30% black
  static const Color shadowHeavy = Color(0x66000000); // 40% black
  static const Color hoverFill = Color(0x0FFFFFFF); // 6% white subtle sheen for dark cards

  static const BesideTokens tokens = BesideTokens(
    background: background,
    sidebar: sidebar,
    card: card,
    tile: tile,
    textPrimary: textPrimary,
    textSecondary: textSecondary,
    border: border,
    accent: accent,
    accentSoft: accentSoft,
    selectedItem: selectedItem,
    glassFill: glassFill,
    glassBorder: glassBorder,
    shadow: shadow,
    buttonPrimary: buttonPrimary,
    buttonPrimaryForeground: buttonPrimaryForeground,
    actionLink: actionLink,
    selectedItemText: selectedItemText,
    selectedItemBorder: selectedItemBorder,
    directionOutgoing: directionOutgoing,
    directionIncoming: directionIncoming,
    codeGlow: codeGlow,
    storeBorder: storeBorder,
    trustedBorder: trustedBorder,
    pendingBorder: pendingBorder,
    folderCardBorder: folderCardBorder,
    logoColor: logoColor,
    shadowLight: shadowLight,
    shadowMedium: shadowMedium,
    shadowHeavy: shadowHeavy,
    hoverFill: hoverFill,
  );
}

/// Centralized dynamic design tokens for Beside.
class BesideColors {
  BesideColors._();

  /// Global reactive theme mode flag (true = Dark, false = Light)
  static bool isDark = true;

  /// Current semantic tokens based on active theme
  static BesideTokens get tokens =>
      isDark ? BesideDarkPalette.tokens : BesideLightPalette.tokens;

  // Semantic Token Getters (from Windows Design System)
  static Color get background => tokens.background;
  static Color get sidebar => tokens.sidebar;
  static Color get card => tokens.card;
  static Color get tile => tokens.tile;
  static Color get textPrimary => tokens.textPrimary;
  static Color get textSecondary => tokens.textSecondary;
  static Color get border => tokens.border;
  static Color get accent => tokens.accent;
  static Color get accentSoft => tokens.accentSoft;
  static Color get selectedItem => tokens.selectedItem;
  static Color get glassFill => tokens.glassFill;
  static Color get glassBorder => tokens.glassBorder;
  static Color get shadow => tokens.shadow;

  // Dedicated Semantic Token Getters
  static Color get buttonPrimary => tokens.buttonPrimary;
  static Color get buttonPrimaryForeground => tokens.buttonPrimaryForeground;
  static Color get buttonPrimaryFg => tokens.buttonPrimaryForeground;
  static Color get actionLink => tokens.actionLink;
  static Color get selectedItemText => tokens.selectedItemText;
  static Color get selectedItemBorder => tokens.selectedItemBorder;
  static Color get directionOutgoing => tokens.directionOutgoing;
  static Color get directionIncoming => tokens.directionIncoming;
  static Color get codeGlow => tokens.codeGlow;
  static Color get storeBorder => tokens.storeBorder;
  static Color get trustedBorder => tokens.trustedBorder;
  static Color get pendingBorder => tokens.pendingBorder;
  static Color get folderCardBorder => tokens.folderCardBorder;
  static Color get logoColor => tokens.logoColor;
  static Color get logoBg => surfaceRaised;
  static Color get shadowLight => tokens.shadowLight;
  static Color get shadowMedium => tokens.shadowMedium;
  static Color get shadowHeavy => tokens.shadowHeavy;
  static Color get hoverFill => tokens.hoverFill;

  /// Semantic file type icon color helper (theme-aware, monochrome in dark mode)
  static Color getFileIconColor(String filename, {bool isDirectory = false}) {
    if (isDark) {
      return isDirectory ? tokens.textPrimary : tokens.textSecondary;
    }
    if (isDirectory) return amber;
    final ext = filename.split('.').last.toLowerCase();
    switch (ext) {
      case 'pdf':
        return const Color(0xFFEF4444); // Red
      case 'png':
      case 'jpg':
      case 'jpeg':
      case 'webp':
      case 'gif':
      case 'svg':
        return const Color(0xFF8B5CF6); // Purple
      case 'mp4':
      case 'mkv':
      case 'mov':
      case 'avi':
      case 'webm':
        return const Color(0xFF3B82F6); // Blue
      case 'mp3':
      case 'flac':
      case 'wav':
      case 'aac':
      case 'm4a':
        return const Color(0xFFF59E0B); // Amber
      case 'apk':
      case 'aab':
        return const Color(0xFF10B981); // Emerald
      case 'zip':
      case '7z':
      case 'rar':
      case 'tar':
      case 'gz':
        return const Color(0xFFF97316); // Orange
      case 'dart':
      case 'rs':
      case 'py':
      case 'js':
      case 'ts':
      case 'json':
      case 'html':
        return teal;
      default:
        return textSecondary;
    }
  }

  // Surfaces & Containers (Compatibility Getters)
  static Color get canvas => background;
  static Color get header =>
      isDark ? BesideDarkPalette.header : BesideLightPalette.header;
  static Color get surface => card;
  static Color get surfaceRaised => isDark
      ? BesideDarkPalette.surfaceRaised
      : BesideLightPalette.surfaceRaised;
  static Color get surfaceElevated => surfaceRaised;
  static Color get surfaceHighlight => isDark
      ? BesideDarkPalette.surfaceHighlight
      : BesideLightPalette.surfaceHighlight;
  static Color get surfaceOverlay => surfaceHighlight;
  static Color get surfaceInput =>
      isDark ? BesideDarkPalette.surfaceInput : BesideLightPalette.surfaceInput;
  static Color get sidebarBg => sidebar;

  // Borders & Dividers
  static Color get borderStrong => border;
  static Color get borderSubtle =>
      isDark ? BesideDarkPalette.borderSubtle : BesideLightPalette.borderSubtle;
  static Color get borderGlow =>
      isDark ? BesideDarkPalette.borderGlow : BesideLightPalette.borderGlow;

  // Typography
  static Color get textMuted =>
      isDark ? BesideDarkPalette.textMuted : BesideLightPalette.textMuted;

  // Brand Accents
  static Color get teal => accent;
  static Color get tealDeep =>
      isDark ? BesideDarkPalette.tealDeep : BesideLightPalette.tealDeep;
  static Color get tealSoft => accentSoft;
  static Color get tealSubtle => accentSoft;
  static Color get tealGlow =>
      isDark ? BesideDarkPalette.tealGlow : BesideLightPalette.tealGlow;
  static Color get accentHover =>
      isDark ? BesideDarkPalette.accentHover : BesideLightPalette.accentHover;
  static Color get accentForeground => isDark
      ? BesideDarkPalette.accentForeground
      : BesideLightPalette.accentForeground;

  // Status Colors
  static Color get verified =>
      isDark ? BesideDarkPalette.verified : BesideLightPalette.verified;
  static Color get verifiedBg =>
      isDark ? BesideDarkPalette.verifiedBg : BesideLightPalette.verifiedBg;
  static Color get amber =>
      isDark ? BesideDarkPalette.amber : BesideLightPalette.amber;
  static Color get amberBg =>
      isDark ? BesideDarkPalette.amberBg : BesideLightPalette.amberBg;
  static Color get danger =>
      isDark ? BesideDarkPalette.danger : BesideLightPalette.danger;
  static Color get dangerBg =>
      isDark ? BesideDarkPalette.dangerBg : BesideLightPalette.dangerBg;
  static Color get indigo =>
      isDark ? BesideDarkPalette.indigo : BesideLightPalette.indigo;
  static Color get indigoBg =>
      isDark ? BesideDarkPalette.indigoBg : BesideLightPalette.indigoBg;
  static Color get purple =>
      isDark ? BesideDarkPalette.purple : BesideLightPalette.purple;
  static Color get purpleBg =>
      isDark ? BesideDarkPalette.purpleBg : BesideLightPalette.purpleBg;

  // Semantic aliases used across Pro licensing & settings components
  static Color get bgPrimary => canvas;
  static Color get bgSurface => surface;
  static Color get bgSurfaceRaised => surfaceRaised;
  static Color get emerald => verified;
  static Color get emeraldSubtle => verifiedBg;
  static Color get coral => danger;
  static Color get coralHover =>
      isDark ? BesideDarkPalette.coralHover : BesideLightPalette.coralHover;
  static Color get coralSubtle => dangerBg;
  static Color get amberSubtle => amberBg;
  static Color get dangerSubtle => dangerBg;

  // Gradients
  static LinearGradient get heroGradient =>
      isDark ? BesideDarkPalette.heroGradient : BesideLightPalette.heroGradient;
  static LinearGradient get cardGradient =>
      isDark ? BesideDarkPalette.cardGradient : BesideLightPalette.cardGradient;

  static LinearGradient get raisedTileGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDark
            ? const [Color(0xFF282A2F), Color(0xFF22242A)]
            : const [Color(0xFFF1F5F9), Color(0xFFE2E8F0)],
      );

  static List<BoxShadow> get cardShadow => [
        BoxShadow(
          color: shadow,
          blurRadius: isDark ? 20.0 : 12.0,
          offset: const Offset(0, 4),
        ),
      ];

  // Avatar Gradients
  static List<LinearGradient> get avatarGradients => isDark
      ? BesideDarkPalette.avatarGradients
      : BesideLightPalette.avatarGradients;

  static LinearGradient getAvatarGradient(int index) {
    final list = avatarGradients;
    return list[index % list.length];
  }
}

/// Theme Extension allowing widgets to read design tokens directly from BuildContext
class BesideThemeTokensExtension
    extends ThemeExtension<BesideThemeTokensExtension> {
  final BesideTokens tokens;

  const BesideThemeTokensExtension({required this.tokens});

  @override
  ThemeExtension<BesideThemeTokensExtension> copyWith({BesideTokens? tokens}) {
    return BesideThemeTokensExtension(tokens: tokens ?? this.tokens);
  }

  @override
  ThemeExtension<BesideThemeTokensExtension> lerp(
    covariant ThemeExtension<BesideThemeTokensExtension>? other,
    double t,
  ) {
    if (other is! BesideThemeTokensExtension) return this;
    return BesideThemeTokensExtension(
      tokens: t < 0.5 ? tokens : other.tokens,
    );
  }
}

/// Reusable UI Component Helpers implementing the Design Brief
class BesideStyles {
  BesideStyles._();

  // Corner Radii
  static const double cardRadius = 18.0;
  static const double panelRadius = 18.0;
  static const double tileRadius = 12.0;
  static const double buttonRadius = 12.0;
  static const double pillRadius = 999.0;

  static TextStyle get headingLg => TextStyle(
        fontSize: 24,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
        color: BesideColors.textPrimary,
      );

  static TextStyle get headingMd => TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.3,
        color: BesideColors.textPrimary,
      );

  static TextStyle get sectionTitle => TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
        color: BesideColors.textPrimary,
      );

  static TextStyle get cardTitle => TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.1,
        color: BesideColors.textPrimary,
      );

  static TextStyle get body => TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w400,
        color: BesideColors.textSecondary,
        height: 1.4,
      );

  static TextStyle get caption => TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: BesideColors.textMuted,
      );

  static TextStyle get mono => TextStyle(
        fontFamily: 'Consolas',
        fontFamilyFallback: const ['Cascadia Code', 'Courier New', 'monospace'],
        fontSize: 12,
        fontWeight: FontWeight.w500,
        color: BesideColors.textSecondary,
      );

  /// High-contrast off-white pill/rounded CTA button from Windows/Showcase
  static ButtonStyle get primaryPillButton => FilledButton.styleFrom(
        backgroundColor: BesideColors.buttonPrimary,
        foregroundColor: BesideColors.buttonPrimaryForeground,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(buttonRadius),
        ),
        textStyle: const TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 13.5,
          letterSpacing: -0.1,
        ),
      );

  /// Dark secondary surface button with 1px border from Windows/Showcase
  static ButtonStyle get secondaryOutlineButton => OutlinedButton.styleFrom(
        backgroundColor: BesideColors.tile,
        foregroundColor: BesideColors.textPrimary,
        side: BorderSide(color: BesideColors.border, width: 1),
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(buttonRadius),
        ),
        textStyle: const TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 13.5,
          letterSpacing: -0.1,
        ),
      );

  // Card Decoration (matching Windows)
  static BoxDecoration cardDecoration({
    BorderRadius? borderRadius,
    Border? border,
    bool hasGradient = true,
    Color? color,
    List<BoxShadow>? boxShadow,
  }) {
    final radius = borderRadius ?? BorderRadius.circular(cardRadius);
    final isDark = BesideColors.isDark;
    return BoxDecoration(
      color: isDark ? (hasGradient ? null : (color ?? BesideColors.card)) : (color ?? BesideColors.card),
      gradient: isDark && hasGradient && color == null
          ? BesideColors.cardGradient
          : null,
      borderRadius: radius,
      border: border ?? Border.all(color: BesideColors.border, width: 1.0),
      boxShadow: boxShadow ??
          [
            BoxShadow(
              color: BesideColors.shadow,
              blurRadius: isDark ? 20.0 : 12.0,
              offset: const Offset(0, 4),
            ),
          ],
    );
  }

  // Small Container / Tile Decoration (matching Windows)
  static BoxDecoration tileDecoration({
    BorderRadius? borderRadius,
    Border? border,
    Color? color,
  }) {
    return BoxDecoration(
      color: color ?? BesideColors.tile,
      borderRadius: borderRadius ?? BorderRadius.circular(tileRadius),
      border: border ?? Border.all(color: BesideColors.border, width: 1.0),
    );
  }

  // Input Field Decoration (matching Windows)
  static InputDecoration inputDecoration({
    String? hintText,
    String? labelText,
    Widget? prefixIcon,
    Widget? suffixIcon,
  }) {
    return InputDecoration(
      hintText: hintText,
      labelText: labelText,
      hintStyle: TextStyle(color: BesideColors.textSecondary, fontSize: 13),
      labelStyle: TextStyle(color: BesideColors.textSecondary, fontSize: 13),
      filled: true,
      fillColor: BesideColors.surfaceInput,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tileRadius),
        borderSide: BorderSide(color: BesideColors.border, width: 1.0),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tileRadius),
        borderSide: BorderSide(color: BesideColors.border, width: 1.0),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(tileRadius),
        borderSide: BorderSide(color: BesideColors.accent, width: 1.5),
      ),
    );
  }

  /// Borderless / container-embedded input decoration to prevent double-border artifacts.
  /// Explicitly sets all border states to [InputBorder.none] and disables theme fill.
  static InputDecoration borderlessInputDecoration({
    String? hintText,
    TextStyle? hintStyle,
    Widget? prefixIcon,
    Widget? suffixIcon,
    EdgeInsetsGeometry? contentPadding,
    bool isDense = true,
  }) {
    return InputDecoration(
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      errorBorder: InputBorder.none,
      focusedErrorBorder: InputBorder.none,
      filled: false,
      fillColor: Colors.transparent,
      hoverColor: Colors.transparent,
      hintText: hintText,
      hintStyle: hintStyle,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      contentPadding: contentPadding,
      isDense: isDense,
    );
  }
}

/// Frosted Glass Element for the Single Focal Dropzone / Card
class BesideGlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final BoxConstraints? constraints;
  final double borderRadius;
  final Color? borderColor;
  final Color? backgroundColor;
  final VoidCallback? onTap;

  const BesideGlassCard({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.constraints,
    this.borderRadius = 20.0,
    this.borderColor,
    this.backgroundColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = BesideColors.isDark;
    final resolvedPadding =
        padding ?? const EdgeInsets.symmetric(horizontal: 20, vertical: 18);

    if (!isDark) {
      final cardWidget = Container(
        margin: margin,
        constraints: constraints,
        decoration: BoxDecoration(
          color: backgroundColor ?? BesideLightPalette.card,
          borderRadius: BorderRadius.circular(borderRadius),
          border: Border.all(
            color: borderColor ?? BesideLightPalette.border,
            width: 1.5,
          ),
          boxShadow: const [
            BoxShadow(
              color: BesideLightPalette.shadow,
              blurRadius: 20,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: onTap != null
            ? Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(borderRadius),
                  hoverColor: BesideColors.hoverFill,
                  child: Padding(padding: resolvedPadding, child: child),
                ),
              )
            : Padding(padding: resolvedPadding, child: child),
      );
      return cardWidget;
    }

    // In dark mode: Frosted glass / carbon card matching Windows
    return Container(
      margin: margin,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: Container(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment.center,
                  radius: 0.9,
                  colors: [
                    Color(0x18FFFFFF),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(borderRadius),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 20.0, sigmaY: 20.0),
              child: Container(
                constraints: constraints,
                decoration: BoxDecoration(
                  color: backgroundColor ?? BesideDarkPalette.glassFill,
                  borderRadius: BorderRadius.circular(borderRadius),
                  border: Border.all(
                    color: borderColor ?? BesideDarkPalette.glassBorder,
                    width: 1.0,
                  ),
                  boxShadow: const [
                    BoxShadow(
                      color: BesideDarkPalette.shadow,
                      blurRadius: 32,
                      offset: Offset(0, 10),
                      spreadRadius: 0,
                    ),
                  ],
                ),
                child: onTap != null
                    ? Material(
                        color: Colors.transparent,
                        child: InkWell(
                          onTap: onTap,
                          borderRadius: BorderRadius.circular(borderRadius),
                          hoverColor: BesideColors.hoverFill,
                          child: Padding(padding: resolvedPadding, child: child),
                        ),
                      )
                    : Padding(padding: resolvedPadding, child: child),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Central Beside Theme provider (identical to Windows)
class BesideTheme {
  BesideTheme._();

  static const List<String> sansFallbacks = [
    'Inter',
    'Segoe UI',
    '-apple-system',
    'BlinkMacSystemFont',
    'Roboto',
    'sans-serif',
  ];

  static TextStyle get heading => const TextStyle(
        fontFamilyFallback: sansFallbacks,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.02,
      );

  static TextStyle get serifHeading => heading;

  static TextStyle get cardTitle => const TextStyle(
        fontFamilyFallback: sansFallbacks,
        fontSize: 15.5,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.01,
      );

  static TextStyle get body => const TextStyle(
        fontFamilyFallback: sansFallbacks,
        fontSize: 13.5,
        fontWeight: FontWeight.normal,
        height: 1.45,
      );

  static TextStyle get caption => const TextStyle(
        fontFamilyFallback: sansFallbacks,
        fontSize: 11.5,
        fontWeight: FontWeight.normal,
        height: 1.4,
      );

  static TextStyle get monoTechnical => const TextStyle(
        fontFamily: 'Consolas',
        fontFamilyFallback: ['Cascadia Code', 'Courier New', 'monospace'],
        fontWeight: FontWeight.w500,
        letterSpacing: 0.02,
      );

  static ThemeData get darkTheme {
    return ThemeData(
      brightness: Brightness.dark,
      scaffoldBackgroundColor: BesideDarkPalette.background,
      useMaterial3: true,
      hoverColor: BesideDarkPalette.hoverFill,
      splashColor: BesideDarkPalette.accent.withValues(alpha: 0.08),
      highlightColor: BesideDarkPalette.hoverFill,
      fontFamilyFallback: sansFallbacks,
      extensions: const [
        BesideThemeTokensExtension(tokens: BesideDarkPalette.tokens),
      ],
      colorScheme: const ColorScheme.dark(
        primary: BesideDarkPalette.textPrimary, // Primary buttons use off-white fill in dark
        onPrimary: BesideDarkPalette.background,
        secondary: BesideDarkPalette.textSecondary,
        surface: BesideDarkPalette.card,
        onSurface: BesideDarkPalette.textPrimary,
        error: BesideDarkPalette.danger,
        onError: BesideDarkPalette.textPrimary,
        outline: BesideDarkPalette.border,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: BesideDarkPalette.background,
        foregroundColor: BesideDarkPalette.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: BesideDarkPalette.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.02,
          fontFamilyFallback: sansFallbacks,
        ),
      ),
      cardTheme: CardThemeData(
        color: BesideDarkPalette.card,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BesideStyles.cardRadius),
          side: const BorderSide(color: BesideDarkPalette.border, width: 1.0),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: BesideDarkPalette.border,
        thickness: 1,
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: BesideDarkPalette.textPrimary, // Off-white fill
          foregroundColor: BesideDarkPalette.background, // Dark text
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BesideStyles.buttonRadius),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.5,
            fontFamilyFallback: sansFallbacks,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: BesideDarkPalette.textPrimary,
          backgroundColor: BesideDarkPalette.tile,
          side: const BorderSide(color: BesideDarkPalette.border, width: 1.0),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BesideStyles.buttonRadius),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.0,
            fontFamilyFallback: sansFallbacks,
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: BesideDarkPalette.card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BesideStyles.tileRadius),
          side: const BorderSide(color: BesideDarkPalette.border, width: 1.0),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: BesideDarkPalette.card,
        surfaceTintColor: Colors.transparent,
        elevation: 20,
        shadowColor: BesideDarkPalette.shadow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BesideStyles.panelRadius),
          side: const BorderSide(color: BesideDarkPalette.border, width: 1.0),
        ),
        titleTextStyle: const TextStyle(
          color: BesideDarkPalette.textPrimary,
          fontSize: 19,
          fontWeight: FontWeight.w700,
          fontFamilyFallback: sansFallbacks,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: Colors.transparent,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: BesideDarkPalette.tile,
        contentTextStyle: const TextStyle(
          color: BesideDarkPalette.textPrimary,
          fontWeight: FontWeight.w500,
          fontSize: 13,
          fontFamilyFallback: sansFallbacks,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BesideStyles.tileRadius),
          side: const BorderSide(color: BesideDarkPalette.border, width: 1.0),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BesideDarkPalette.accent;
          }
          return BesideDarkPalette.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BesideDarkPalette.accentSoft;
          }
          return BesideDarkPalette.tile;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BesideDarkPalette.accent.withValues(alpha: 0.5);
          }
          return BesideDarkPalette.border;
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: BesideDarkPalette.surfaceInput,
        hintStyle:
            const TextStyle(color: BesideDarkPalette.textSecondary, fontSize: 13),
        labelStyle:
            const TextStyle(color: BesideDarkPalette.textSecondary, fontSize: 13),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BesideStyles.tileRadius),
          borderSide: const BorderSide(color: BesideDarkPalette.border, width: 1.0),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BesideStyles.tileRadius),
          borderSide: const BorderSide(color: BesideDarkPalette.border, width: 1.0),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BesideStyles.tileRadius),
          borderSide:
              const BorderSide(color: BesideDarkPalette.accent, width: 1.5),
        ),
      ),
    );
  }

  static ThemeData get lightTheme {
    return ThemeData(
      brightness: Brightness.light,
      scaffoldBackgroundColor: BesideLightPalette.background,
      useMaterial3: true,
      hoverColor: BesideLightPalette.hoverFill,
      splashColor: BesideLightPalette.accent.withValues(alpha: 0.08),
      highlightColor: BesideLightPalette.hoverFill,
      fontFamilyFallback: sansFallbacks,
      extensions: const [
        BesideThemeTokensExtension(tokens: BesideLightPalette.tokens),
      ],
      colorScheme: const ColorScheme.light(
        primary: BesideLightPalette.accent,
        onPrimary: BesideLightPalette.accentForeground,
        secondary: BesideLightPalette.textSecondary,
        surface: BesideLightPalette.surface,
        onSurface: BesideLightPalette.textPrimary,
        error: BesideLightPalette.danger,
        onError: BesideLightPalette.accentForeground,
        outline: BesideLightPalette.border,
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: BesideLightPalette.header,
        foregroundColor: BesideLightPalette.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: BesideLightPalette.textPrimary,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.02,
          fontFamilyFallback: sansFallbacks,
        ),
      ),
      cardTheme: CardThemeData(
        color: BesideLightPalette.card,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BesideStyles.cardRadius),
          side: const BorderSide(color: BesideLightPalette.border, width: 1.0),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: BesideLightPalette.border,
        thickness: 1,
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return BesideLightPalette.tile;
            }
            if (states.contains(WidgetState.hovered) ||
                states.contains(WidgetState.pressed)) {
              return BesideLightPalette.accentHover;
            }
            return BesideLightPalette.accent;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.disabled)) {
              return BesideLightPalette.textMuted;
            }
            return BesideLightPalette.accentForeground;
          }),
          elevation: const WidgetStatePropertyAll(0),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(BesideStyles.buttonRadius),
            ),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontWeight: FontWeight.w600,
              fontSize: 13.5,
              fontFamilyFallback: sansFallbacks,
            ),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: BesideLightPalette.textPrimary,
          backgroundColor: BesideLightPalette.tile,
          side: const BorderSide(color: BesideLightPalette.border, width: 1.0),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(BesideStyles.buttonRadius),
          ),
          textStyle: const TextStyle(
            fontWeight: FontWeight.w600,
            fontSize: 13.0,
            fontFamilyFallback: sansFallbacks,
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: BesideLightPalette.card,
        surfaceTintColor: Colors.transparent,
        elevation: 8,
        shadowColor: BesideLightPalette.shadowMedium,
        textStyle: const TextStyle(
          color: BesideLightPalette.textPrimary,
          fontSize: 13,
          fontFamilyFallback: sansFallbacks,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BesideStyles.tileRadius),
          side: const BorderSide(color: BesideLightPalette.border, width: 1.0),
        ),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: BesideLightPalette.card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: BesideLightPalette.border, width: 1.0),
          boxShadow: const [
            BoxShadow(
              color: BesideLightPalette.shadowMedium,
              blurRadius: 10,
              offset: Offset(0, 4),
            ),
          ],
        ),
        textStyle: const TextStyle(
          color: BesideLightPalette.textPrimary,
          fontSize: 12,
          fontWeight: FontWeight.w500,
          fontFamilyFallback: sansFallbacks,
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: BesideLightPalette.card,
        surfaceTintColor: Colors.transparent,
        elevation: 16,
        shadowColor: BesideLightPalette.shadowHeavy,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BesideStyles.panelRadius),
          side: const BorderSide(color: BesideLightPalette.border, width: 1.0),
        ),
        titleTextStyle: const TextStyle(
          color: BesideLightPalette.textPrimary,
          fontSize: 19,
          fontWeight: FontWeight.w700,
          fontFamilyFallback: sansFallbacks,
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        modalBackgroundColor: Colors.transparent,
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: BesideLightPalette.card,
        contentTextStyle: const TextStyle(
          color: BesideLightPalette.textPrimary,
          fontWeight: FontWeight.w500,
          fontSize: 13,
          fontFamilyFallback: sansFallbacks,
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(BesideStyles.tileRadius),
          side: const BorderSide(color: BesideLightPalette.border, width: 1.0),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BesideLightPalette.accentForeground;
          }
          return BesideLightPalette.textSecondary;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BesideLightPalette.accent;
          }
          return BesideLightPalette.tile;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return BesideLightPalette.accent;
          }
          return BesideLightPalette.border;
        }),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: BesideLightPalette.surfaceInput,
        hintStyle:
            const TextStyle(color: BesideLightPalette.textMuted, fontSize: 13),
        labelStyle: const TextStyle(
            color: BesideLightPalette.textSecondary, fontSize: 13),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BesideStyles.tileRadius),
          borderSide:
              const BorderSide(color: BesideLightPalette.border, width: 1.0),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BesideStyles.tileRadius),
          borderSide:
              const BorderSide(color: BesideLightPalette.border, width: 1.0),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(BesideStyles.tileRadius),
          borderSide:
              const BorderSide(color: BesideLightPalette.accent, width: 1.5),
        ),
      ),
    );
  }
}

/// Safely pops the modal route associated with [context] without ever popping
/// the root application route (`_history.first`) or double-popping a route that
/// is already transitioning out.
///
/// Returns `true` if the route was active/current and popped, or `false` if no
/// pop was performed.
bool safePopRoute<T extends Object?>(BuildContext context, [T? result]) {
  if (!context.mounted) return false;
  final nav = Navigator.maybeOf(context);
  if (nav == null || !nav.canPop()) return false;
  final route = ModalRoute.of(context);
  if (route != null) {
    if (route.isFirst || !route.isCurrent) return false;
  }
  nav.pop<T>(result);
  return true;
}
