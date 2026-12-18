import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'beside_theme.dart';

/// Realistic SVG vector graphics for devices (desktop, laptop, smartphone, tablet)
/// matching the Beside Windows & Android design system specification.
class BesideDeviceSvgs {
  BesideDeviceSvgs._();

  // Canonical asset paths (registered in pubspec.yaml assets/devices/)
  static const String desktopAsset = 'assets/devices/desktop.svg';
  static const String laptopAsset = 'assets/devices/laptop.svg';
  static const String phoneAsset = 'assets/devices/phone.svg';
  static const String tabletAsset = 'assets/devices/tablet.svg';

  static const String desktop = '''<svg xmlns="http://www.w3.org/2000/svg" width="1000" height="700" viewBox="0 0 1000 700">
<defs>
  <linearGradient id="metal" x1="0" y1="0" x2="1" y2="1">
    <stop stop-color="#F4F4F5"/>
    <stop offset="1" stop-color="#AEB1B6"/>
  </linearGradient>
</defs>
<ellipse cx="500" cy="620" rx="270" ry="20" fill="#202124" opacity=".15"/>
<!-- Wider widescreen monitor -->
<rect x="100" y="55" width="800" height="420" rx="20" fill="#17191D" stroke="#202124" stroke-width="3"/>
<rect x="117" y="72" width="766" height="386" rx="5" fill="#FFFFFF"/>
<circle cx="500" cy="63" r="3" fill="#55585F"/>
<!-- Centered stand -->
<path d="M455 475 L545 475 L560 550 L440 550 Z"
      fill="url(#metal)" stroke="#202124" stroke-width="2"/>
<path d="M440 547 L560 547 L620 581 Q625 587 610 589 L390 589 Q375 587 380 581 Z"
      fill="url(#metal)" stroke="#202124" stroke-width="2"/>
<path d="M390 581 Q500 590 610 581" fill="none" stroke="#FFFFFF" stroke-width="2"/>
</svg>''';

  static const String laptop = '''<svg xmlns="http://www.w3.org/2000/svg" width="900" height="620" viewBox="0 0 900 620">
<defs>
  <linearGradient id="metal" x1="0" y1="0" x2="0.2" y2="1">
    <stop stop-color="#F4F4F5"/>
    <stop offset=".5" stop-color="#D9D9DB"/>
    <stop offset="1" stop-color="#AEB1B6"/>
  </linearGradient>
</defs>
<ellipse cx="450" cy="515" rx="340" ry="18" fill="#202124" opacity=".15"/>
<!-- Wide display -->
<rect x="155" y="45" width="590" height="365" rx="17" fill="#17191D" stroke="#202124" stroke-width="3"/>
<rect x="171" y="61" width="558" height="333" rx="5" fill="#FFFFFF"/>
<circle cx="450" cy="52" r="3" fill="#55585F"/>
<!-- Base matches the display width -->
<path d="M155 410 L745 410 L810 485 Q815 493 798 496 L102 496 Q85 493 90 485 Z"
      fill="url(#metal)" stroke="#202124" stroke-width="2"/>
<path d="M155 410 L745 410 L766 435 L134 435 Z"
      fill="#D9D9DB" stroke="#AEB1B6"/>
<!-- Trackpad -->
<path d="M350 420 L550 420 L570 438 L330 438 Z"
      fill="#B8BBC0" stroke="#A4A6AB"/>
<path d="M100 488 Q450 501 800 488" fill="none" stroke="#FFFFFF" stroke-width="2"/>
</svg>''';

  static const String smartphone = '''<svg xmlns="http://www.w3.org/2000/svg" width="600" height="520" viewBox="0 0 600 520">
<defs>
  <linearGradient id="metal" x1="0" y1="0" x2="1" y2="1">
    <stop stop-color="#41444A"/>
    <stop offset=".45" stop-color="#17191D"/>
    <stop offset="1" stop-color="#08090B"/>
  </linearGradient>
  <linearGradient id="side" x1="0" y1="0" x2="1" y2="0">
    <stop stop-color="#8E9197"/>
    <stop offset=".5" stop-color="#D9D9DB"/>
    <stop offset="1" stop-color="#777A80"/>
  </linearGradient>
</defs>

<!-- Soft shadow -->
<ellipse cx="300" cy="460" rx="128" ry="13"
         fill="#202124" opacity=".17"/>

<!-- Outer metallic frame -->
<rect x="183" y="25" width="234" height="425" rx="37"
      fill="url(#side)" stroke="#202124" stroke-width="2"/>

<!-- Dark phone body -->
<rect x="188" y="22" width="224" height="425" rx="35"
      fill="url(#metal)" stroke="#202124" stroke-width="2.5"/>

<!-- White screen -->
<rect x="200" y="36" width="200" height="397" rx="26"
      fill="#FFFFFF" stroke="#08090B" stroke-width="1.5"/>

<!-- Front camera and speaker island -->
<rect x="252" y="42" width="96" height="19" rx="9.5"
      fill="#17191D"/>
<circle cx="334" cy="51.5" r="3" fill="#55585F"/>

<!-- Left-side buttons -->
<rect x="180" y="115" width="5" height="43" rx="2.5"
      fill="#A6A9AF" stroke="#202124"/>
<rect x="180" y="169" width="5" height="30" rx="2.5"
      fill="#A6A9AF" stroke="#202124"/>

<!-- Right-side button -->
<rect x="415" y="132" width="5" height="58" rx="2.5"
      fill="#A6A9AF" stroke="#202124"/>
</svg>''';

  static const String tablet = '''<svg xmlns="http://www.w3.org/2000/svg" width="620" height="780" viewBox="0 0 620 780">
<defs>
  <linearGradient id="frame" x1="0" y1="0" x2="1" y2="1">
    <stop stop-color="#3A3D43"/><stop offset=".5" stop-color="#17191D"/><stop offset="1" stop-color="#08090B"/>
  </linearGradient>
</defs>
<ellipse cx="310" cy="710" rx="180" ry="18" fill="#202124" opacity=".16"/>
<rect x="100" y="40" width="420" height="660" rx="34" fill="url(#frame)" stroke="#202124" stroke-width="3"/>
<rect x="115" y="57" width="390" height="626" rx="22" fill="#FFFFFF" stroke="#08090B" stroke-width="1.5"/>
<circle cx="310" cy="48" r="3" fill="#55585F"/>
<circle cx="310" cy="691" r="3" fill="#55585F"/>
<path d="M104 145 V250 M516 175 V235" fill="none" stroke="#55585F" stroke-width="3" stroke-linecap="round"/>
</svg>''';

  /// Normalizes a device category string (`phone`, `laptop`, `desktop`, `tablet`).
  static String normalizeCategory(String? category, {String? fallbackName}) {
    final lower = (category ?? '').trim().toLowerCase();
    if (lower == 'phone' ||
        lower == 'laptop' ||
        lower == 'desktop' ||
        lower == 'tablet') {
      return lower;
    }
    final name = (fallbackName ?? '').toLowerCase();
    if (name.contains('phone') ||
        name.contains('android') ||
        name.contains('pixel') ||
        name.contains('iphone') ||
        name.contains('galaxy') ||
        name.contains('redmi') ||
        name.contains('note') ||
        name.contains('xiaomi') ||
        name.contains('oneplus')) {
      return 'phone';
    }
    if (name.contains('ipad') ||
        name.contains('tablet') ||
        name.contains('tab')) {
      return 'tablet';
    }
    if (name.contains('macbook') ||
        name.contains('laptop') ||
        name.contains('thinkpad') ||
        name.contains('notebook') ||
        name.contains('surface')) {
      return 'laptop';
    }
    if (name.contains('desktop') ||
        name.contains('pc') ||
        name.contains('tower') ||
        name.contains('rig') ||
        name.contains('workstation') ||
        name.contains('imac') ||
        name.contains('windows')) {
      return 'desktop';
    }
    return 'phone';
  }

  /// Resolves the matching SVG string from device type and/or device name.
  static String getSvgForDeviceType(String? type, [String? deviceName]) {
    final lowerType = (type ?? '').trim().toLowerCase();
    final lowerName = (deviceName ?? '').trim().toLowerCase();

    if (lowerType.contains('phone') ||
        lowerType.contains('mobile') ||
        lowerType.contains('android') ||
        lowerType.contains('iphone')) {
      return smartphone;
    }
    if (lowerType.contains('tablet') || lowerType.contains('ipad')) {
      return tablet;
    }
    if (lowerType.contains('desktop') ||
        lowerType.contains('workstation') ||
        lowerType.contains('pc') ||
        lowerType.contains('imac')) {
      return desktop;
    }
    if (lowerType.contains('laptop') ||
        lowerType.contains('macbook') ||
        lowerType.contains('notebook') ||
        lowerType.contains('surface')) {
      return laptop;
    }

    // Name heuristic
    if (lowerName.contains('phone') ||
        lowerName.contains('pixel') ||
        lowerName.contains('galaxy') ||
        lowerName.contains('iphone') ||
        lowerName.contains('redmi') ||
        lowerName.contains('note') ||
        lowerName.contains('xiaomi')) {
      return smartphone;
    }
    if (lowerName.contains('tablet') ||
        lowerName.contains('ipad') ||
        lowerName.contains('tab')) {
      return tablet;
    }
    if (lowerName.contains('desktop') ||
        lowerName.contains('pc') ||
        lowerName.contains('tower') ||
        lowerName.contains('rig') ||
        lowerName.contains('workstation')) {
      return desktop;
    }
    if (lowerName.contains('laptop') ||
        lowerName.contains('macbook') ||
        lowerName.contains('thinkpad') ||
        lowerName.contains('notebook') ||
        lowerName.contains('surface') ||
        lowerName.contains('windows')) {
      return laptop;
    }

    // Default to smartphone on Android when unspecified
    return smartphone;
  }

  /// Resolves the matching asset file path from device type and/or device name.
  static String getAssetForDeviceType(String? type, [String? deviceName]) {
    final lowerType = (type ?? '').trim().toLowerCase();
    final lowerName = (deviceName ?? '').trim().toLowerCase();

    if (lowerType.contains('phone') ||
        lowerType.contains('mobile') ||
        lowerType.contains('android') ||
        lowerType.contains('iphone') ||
        lowerName.contains('phone') ||
        lowerName.contains('pixel') ||
        lowerName.contains('galaxy') ||
        lowerName.contains('iphone') ||
        lowerName.contains('redmi') ||
        lowerName.contains('note') ||
        lowerName.contains('xiaomi')) {
      return phoneAsset;
    }
    if (lowerType.contains('tablet') ||
        lowerType.contains('ipad') ||
        lowerName.contains('tablet') ||
        lowerName.contains('ipad') ||
        lowerName.contains('tab')) {
      return tabletAsset;
    }
    if (lowerType.contains('desktop') ||
        lowerType.contains('workstation') ||
        lowerType.contains('pc') ||
        lowerType.contains('imac') ||
        lowerName.contains('desktop') ||
        lowerName.contains('pc') ||
        lowerName.contains('tower') ||
        lowerName.contains('rig') ||
        lowerName.contains('workstation')) {
      return desktopAsset;
    }

    return laptopAsset;
  }

  /// Resolves the corresponding Material icon for a device category.
  static IconData iconForCategory(String? category, {String? fallbackName}) {
    switch (normalizeCategory(category, fallbackName: fallbackName)) {
      case 'laptop':
        return Icons.laptop_mac_rounded;
      case 'desktop':
        return Icons.desktop_windows_rounded;
      case 'tablet':
        return Icons.tablet_mac_rounded;
      case 'phone':
      default:
        return Icons.smartphone_rounded;
    }
  }
}

/// A reusable widget that renders realistic device SVGs (`assets/devices/*.svg`)
/// identical to the Windows application (`DeviceSvgImage`).
class DeviceSvgImage extends StatelessWidget {
  final String? deviceType;
  final String? deviceName;
  final double? width;
  final double? height;
  final BoxFit fit;

  const DeviceSvgImage({
    super.key,
    this.deviceType,
    this.deviceName,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
  });

  @override
  Widget build(BuildContext context) {
    final svgCode = BesideDeviceSvgs.getSvgForDeviceType(deviceType, deviceName);
    return SvgPicture.string(
      svgCode,
      width: width,
      height: height,
      fit: fit,
    );
  }
}

/// Compatibility wrapper around `DeviceSvgImage`.
class BesideDeviceVectorIcon extends StatelessWidget {
  final String category;
  final double size;
  final Color? color;
  final Color? accentColor;

  const BesideDeviceVectorIcon({
    super.key,
    required this.category,
    this.size = 24,
    this.color,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    return DeviceSvgImage(
      deviceType: category,
      width: size,
      height: size,
    );
  }
}

/// Circular/squircle device avatar with realistic `DeviceSvgImage` on a
/// `BesideColors.tile` (`#282A2F`) surface and a bottom-right status beacon dot,
/// identical to `_buildDeviceTypeBadge` in the Windows application.
class BesideDeviceAvatar extends StatelessWidget {
  final String category;
  final String? fallbackName;
  final double size;
  final bool isOnline;
  final bool isTrusted;
  final bool isHighlight;

  const BesideDeviceAvatar({
    super.key,
    required this.category,
    this.fallbackName,
    this.size = 46,
    this.isOnline = true,
    this.isTrusted = false,
    this.isHighlight = false,
  });

  @override
  Widget build(BuildContext context) {
    final normalized = BesideDeviceSvgs.normalizeCategory(
      category,
      fallbackName: fallbackName,
    );
    final dotSize = (size * 0.25).clamp(10.0, 14.0);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: isHighlight
                  ? BesideColors.surfaceRaised
                  : BesideColors.tile,
              border: Border.all(
                color: isTrusted
                    ? BesideColors.trustedBorder
                    : BesideColors.border,
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: BesideColors.shadowLight,
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Center(
              child: DeviceSvgImage(
                deviceType: normalized,
                deviceName: fallbackName,
                width: size * 0.62,
                height: size * 0.62,
              ),
            ),
          ),
          Positioned(
            right: 0,
            bottom: 0,
            child: Container(
              width: dotSize,
              height: dotSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: isOnline ? BesideColors.accent : BesideColors.textMuted,
                border: Border.all(
                  color: BesideColors.card,
                  width: 2.0,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
