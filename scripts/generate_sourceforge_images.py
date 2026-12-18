#!/usr/bin/env python3
"""
Generate SourceForge Storefront Presentation Images
===================================================
Produces high-resolution 1920x1080 (16:9 landscape) screenshot showcase cards
and 512x512 square project icons for both Beside for Windows and Beside for Android.

Output directories:
- marketing/storefronts/sourceforge/windows/
- marketing/storefronts/sourceforge/android/
"""

import os
import sys
import math
from PIL import Image, ImageDraw, ImageFont, ImageFilter

ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUTPUT_WIN_DIR = os.path.join(ROOT_DIR, "marketing", "platforms", "sourceforge", "windows")
OUTPUT_DROID_DIR = os.path.join(ROOT_DIR, "marketing", "platforms", "sourceforge", "android")

FONT_BOLD = "C:/Windows/Fonts/segoeuib.ttf"
FONT_REG = "C:/Windows/Fonts/segoeui.ttf"
FONT_SEMI = "C:/Windows/Fonts/segoeuisl.ttf" if os.path.exists("C:/Windows/Fonts/segoeuisl.ttf") else FONT_REG

# Brand Palette
BG_COLOR = (11, 15, 20, 255)         # #0B0F14 obsidian
SURFACE_COLOR = (22, 27, 34, 255)    # #161B22 dark card
BORDER_COLOR = (48, 54, 61, 255)     # #30363D border
TEXT_WHITE = (255, 255, 255, 255)
TEXT_MUTED = (148, 163, 184, 255)    # #94A3B8 slate
EMERALD = (16, 185, 129, 255)        # #10B981
EMERALD_BG = (6, 78, 59, 255)        # #064E3B dark emerald pill
EMERALD_BORDER = (16, 185, 129, 140)


def create_ambient_background(width=1920, height=1080, glow_center=(960, 540), glow_radius=700):
    """Creates dark obsidian background with subtle radial emerald glow."""
    base = Image.new("RGBA", (width, height), BG_COLOR)
    glow = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    glow_draw = ImageDraw.Draw(glow)
    
    # Draw soft radial concentric circles
    gx, gy = glow_center
    steps = 30
    for r in range(glow_radius, 0, -int(glow_radius / steps)):
        factor = 1.0 - (r / glow_radius)
        alpha = int(45 * (factor ** 2.2))
        glow_draw.ellipse(
            [gx - r, gy - r, gx + r, gy + r],
            fill=(16, 185, 129, alpha)
        )
    
    glow = glow.filter(ImageFilter.GaussianBlur(radius=60))
    return Image.alpha_composite(base, glow)


def add_rounded_rectangle(draw, box, radius, fill=None, outline=None, width=1):
    """Draws rounded rectangle with optional fill and outline."""
    draw.rounded_rectangle(box, radius=radius, fill=fill, outline=outline, width=width)


def get_logo():
    logo_path = os.path.join(ROOT_DIR, "assets", "logo.png")
    if os.path.exists(logo_path):
        return Image.open(logo_path).convert("RGBA")
    return None


# ==============================================================================
# 1. SQUARE PROJECT ICONS (512x512)
# ==============================================================================

def generate_project_icon(platform_name, filename, out_dir):
    """Generates 512x512 square icon optimized for SourceForge Project Logo."""
    size = 512
    img = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    draw = ImageDraw.Draw(img)

    # Squircle background
    pad = 16
    rect = [pad, pad, size - pad, size - pad]
    add_rounded_rectangle(draw, rect, radius=88, fill=(13, 17, 23, 255), outline=EMERALD_BORDER, width=3)

    # Ambient glow behind logo
    glow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    glow_draw = ImageDraw.Draw(glow)
    center = size // 2
    r = 160
    for step in range(r, 0, -10):
        factor = 1.0 - (step / r)
        alpha = int(55 * (factor ** 2))
        glow_draw.ellipse([center - step, center - step, center + step, center + step], fill=(16, 185, 129, alpha))
    glow = glow.filter(ImageFilter.GaussianBlur(radius=30))
    img = Image.alpha_composite(img, glow)
    draw = ImageDraw.Draw(img)

    # Logo
    logo = get_logo()
    if logo:
        logo_w, logo_h = 270, 270
        logo_resized = logo.resize((logo_w, logo_h), Image.Resampling.LANCZOS)
        logo_x = (size - logo_w) // 2
        logo_y = (size - logo_h) // 2 - 20
        img.alpha_composite(logo_resized, (logo_x, logo_y))

    # Platform badge capsule
    badge_w, badge_h = 200, 44
    badge_x = (size - badge_w) // 2
    badge_y = size - 88
    add_rounded_rectangle(draw, [badge_x, badge_y, badge_x + badge_w, badge_y + badge_h], radius=22,
                          fill=(6, 78, 59, 230), outline=EMERALD, width=2)
    font_badge = ImageFont.truetype(FONT_BOLD, 20)
    badge_text = platform_name.upper()
    bbox = font_badge.getbbox(badge_text)
    tw, th = bbox[2] - bbox[0], bbox[3] - bbox[1]
    draw.text((badge_x + (badge_w - tw) // 2, badge_y + (badge_h - th) // 2 - 2), badge_text, fill=TEXT_WHITE, font=font_badge)

    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, filename)
    img.save(out_path, "PNG", optimize=True)
    print(f"Generated Icon: {out_path} ({size}x{size})")


# ==============================================================================
# 2. WINDOWS DESKTOP SCREENSHOT SHOWCASE CARDS (1920x1080)
# ==============================================================================

def generate_windows_card(title, subtitle, badges, screenshot_name, filename, out_dir):
    """
    Renders 1920x1080 framed Windows application card with realistic window bar,
    drop shadow, header metadata, and feature badges.
    """
    canvas = create_ambient_background(1920, 1080, glow_center=(960, 500), glow_radius=850)
    draw = ImageDraw.Draw(canvas)

    # 1. Top Header
    logo = get_logo()
    if logo:
        logo_small = logo.resize((40, 40), Image.Resampling.LANCZOS)
        canvas.alpha_composite(logo_small, (80, 40))

    font_title = ImageFont.truetype(FONT_BOLD, 26)
    font_sub = ImageFont.truetype(FONT_REG, 17)
    draw.text((134, 42), "BESIDE FOR WINDOWS", fill=TEXT_WHITE, font=font_title)
    
    # Version pill
    add_rounded_rectangle(draw, [430, 44, 520, 72], radius=14, fill=EMERALD_BG, outline=EMERALD, width=1)
    font_v = ImageFont.truetype(FONT_BOLD, 14)
    draw.text((446, 49), "v0.2.0", fill=TEXT_WHITE, font=font_v)

    # Right side category pill
    add_rounded_rectangle(draw, [1530, 42, 1840, 74], radius=16, fill=(22, 27, 34, 255), outline=BORDER_COLOR, width=1)
    font_cat = ImageFont.truetype(FONT_BOLD, 14)
    draw.text((1552, 49), "ZERO CLOUD • LOCAL WI-FI", fill=EMERALD, font=font_cat)

    # Subtitle / Section title
    font_sec = ImageFont.truetype(FONT_BOLD, 30)
    draw.text((80, 92), title, fill=TEXT_WHITE, font=font_sec)
    draw.text((80, 134), subtitle, fill=TEXT_MUTED, font=font_sub)

    # 2. Desktop Screenshot Window Frame
    sc_path = os.path.join(ROOT_DIR, "mockups", "windows-screenshots", screenshot_name)
    if os.path.exists(sc_path):
        sc_img = Image.open(sc_path).convert("RGBA")
        
        # Target window frame dimensions
        win_w, win_h = 1500, 740
        titlebar_h = 36
        content_h = win_h - titlebar_h
        
        # Resize screenshot to fit content area smoothly
        sc_resized = sc_img.resize((win_w, content_h), Image.Resampling.LANCZOS)
        
        # Assemble Window frame
        window_img = Image.new("RGBA", (win_w, win_h), (0, 0, 0, 0))
        win_draw = ImageDraw.Draw(window_img)
        
        # Window background & titlebar
        add_rounded_rectangle(win_draw, [0, 0, win_w, win_h], radius=12, fill=(22, 27, 34, 255), outline=(60, 68, 77, 255), width=2)
        win_draw.rectangle([0, titlebar_h, win_w, win_h], fill=(13, 17, 23, 255))
        
        # Titlebar window buttons (Windows Fluent / modern style)
        win_draw.ellipse([20, 12, 32, 24], fill=(239, 68, 68, 255))   # Red
        win_draw.ellipse([42, 12, 54, 24], fill=(245, 158, 11, 255))  # Yellow
        win_draw.ellipse([64, 12, 76, 24], fill=(16, 185, 129, 255))  # Green
        
        font_win_title = ImageFont.truetype(FONT_REG, 13)
        win_title_text = f"Beside v0.2.0 - {title}"
        win_draw.text((win_w // 2 - 120, 10), win_title_text, fill=TEXT_MUTED, font=font_win_title)
        
        # Paste resized screenshot below titlebar
        window_img.alpha_composite(sc_resized, (0, titlebar_h))
        
        # Re-apply outer border for clean anti-aliased edge
        add_rounded_rectangle(win_draw, [0, 0, win_w, win_h], radius=12, fill=None, outline=(60, 68, 77, 255), width=2)

        # Shadow beneath window
        shadow = Image.new("RGBA", (win_w + 80, win_h + 80), (0, 0, 0, 0))
        sh_draw = ImageDraw.Draw(shadow)
        sh_draw.rounded_rectangle([20, 20, win_w + 60, win_h + 60], radius=24, fill=(0, 0, 0, 180))
        shadow = shadow.filter(ImageFilter.GaussianBlur(radius=24))

        win_x = (1920 - win_w) // 2
        win_y = 180
        canvas.alpha_composite(shadow, (win_x - 40, win_y - 25))
        canvas.alpha_composite(window_img, (win_x, win_y))

    # 3. Bottom Feature Badges Bar
    badge_font = ImageFont.truetype(FONT_BOLD, 15)
    total_w = sum(badge_font.getbbox(b)[2] - badge_font.getbbox(b)[0] + 50 for b in badges) + (len(badges) - 1) * 20
    cur_x = (1920 - total_w) // 2
    b_y = 970

    for badge in badges:
        bbox = badge_font.getbbox(badge)
        bw = (bbox[2] - bbox[0]) + 44
        bh = 38
        add_rounded_rectangle(draw, [cur_x, b_y, cur_x + bw, b_y + bh], radius=19,
                              fill=(22, 27, 34, 230), outline=BORDER_COLOR, width=1)
        # Small emerald dot
        draw.ellipse([cur_x + 14, b_y + 14, cur_x + 22, b_y + 22], fill=EMERALD)
        draw.text((cur_x + 30, b_y + 8), badge, fill=TEXT_WHITE, font=badge_font)
        cur_x += bw + 20

    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, filename)
    canvas.save(out_path, "PNG", optimize=True)
    print(f"Generated Windows Card: {out_path} (1920x1080)")


# ==============================================================================
# 3. ANDROID MOBILE SCREENSHOT SHOWCASE CARDS (1920x1080)
# ==============================================================================

def generate_android_single_card(title, subtitle, feature_items, mockup_name, filename, out_dir):
    """
    Renders 1920x1080 presentation card:
    - Left side: High-contrast presentation with branding, headings, and 3 structured feature cards.
    - Right side: Framed Android Smartphone Mockup with realistic drop shadow.
    """
    canvas = create_ambient_background(1920, 1080, glow_center=(1440, 540), glow_radius=750)
    draw = ImageDraw.Draw(canvas)

    # 1. Left Presentation Column
    left_x = 90
    logo = get_logo()
    if logo:
        logo_small = logo.resize((48, 48), Image.Resampling.LANCZOS)
        canvas.alpha_composite(logo_small, (left_x, 70))

    font_brand = ImageFont.truetype(FONT_BOLD, 28)
    draw.text((left_x + 64, 76), "BESIDE FOR ANDROID", fill=TEXT_WHITE, font=font_brand)

    # Version Pill
    add_rounded_rectangle(draw, [left_x + 400, 78, left_x + 490, 108], radius=15, fill=EMERALD_BG, outline=EMERALD, width=1)
    font_v = ImageFont.truetype(FONT_BOLD, 15)
    draw.text((left_x + 416, 84), "v0.2.0", fill=TEXT_WHITE, font=font_v)

    # Main Headline
    font_head = ImageFont.truetype(FONT_BOLD, 42)
    font_sub = ImageFont.truetype(FONT_REG, 20)
    draw.text((left_x, 150), title, fill=TEXT_WHITE, font=font_head)
    draw.text((left_x, 212), subtitle, fill=TEXT_MUTED, font=font_sub)

    # 3 Structured Feature Highlight Cards
    card_y = 280
    card_w = 880
    card_h = 106
    card_gap = 24

    font_feat_title = ImageFont.truetype(FONT_BOLD, 19)
    font_feat_desc = ImageFont.truetype(FONT_REG, 15)

    for item in feature_items:
        # Card container
        add_rounded_rectangle(draw, [left_x, card_y, left_x + card_w, card_y + card_h], radius=16,
                              fill=(22, 27, 34, 210), outline=BORDER_COLOR, width=1)

        # Left emerald accent bar
        add_rounded_rectangle(draw, [left_x, card_y + 14, left_x + 5, card_y + card_h - 14], radius=2,
                              fill=EMERALD)

        # Title
        draw.text((left_x + 28, card_y + 18), item["title"], fill=TEXT_WHITE, font=font_feat_title)
        # Description
        draw.text((left_x + 28, card_y + 52), item["desc"], fill=TEXT_MUTED, font=font_feat_desc)

        card_y += card_h + card_gap

    # Bottom Guarantee Tag
    font_tag = ImageFont.truetype(FONT_BOLD, 15)
    tag_box = [left_x, card_y + 20, left_x + 560, card_y + 64]
    add_rounded_rectangle(draw, tag_box, radius=22, fill=(16, 185, 129, 25), outline=EMERALD_BORDER, width=1)
    draw.ellipse([left_x + 18, card_y + 36, left_x + 28, card_y + 46], fill=EMERALD)
    draw.text((left_x + 38, card_y + 30), "Direct P2P • No Cloud • Zero Telemetry • 100% Private", fill=EMERALD, font=font_tag)

    # 2. Right Column: Scaled Phone Mockup
    phone_path = os.path.join(ROOT_DIR, "mockups", "android", mockup_name)
    if os.path.exists(phone_path):
        phone_img = Image.open(phone_path).convert("RGBA")
        
        # Scale phone so height is 940px (natural vertical fit within 1080)
        target_h = 940
        aspect = phone_img.width / phone_img.height
        target_w = int(target_h * aspect)
        phone_resized = phone_img.resize((target_w, target_h), Image.Resampling.LANCZOS)

        phone_x = 1260
        phone_y = (1080 - target_h) // 2

        # Shadow behind phone
        shadow = Image.new("RGBA", (target_w + 60, target_h + 60), (0, 0, 0, 0))
        sh_draw = ImageDraw.Draw(shadow)
        sh_draw.rounded_rectangle([20, 20, target_w + 40, target_h + 40], radius=48, fill=(0, 0, 0, 190))
        shadow = shadow.filter(ImageFilter.GaussianBlur(radius=30))

        canvas.alpha_composite(shadow, (phone_x - 20, phone_y - 15))
        canvas.alpha_composite(phone_resized, (phone_x, phone_y))

    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, filename)
    canvas.save(out_path, "PNG", optimize=True)
    print(f"Generated Android Card: {out_path} (1920x1080)")


def generate_android_dual_card(title, subtitle, left_mockup, right_mockup, badges, filename, out_dir):
    """
    Renders 1920x1080 dual-phone workflow card showing two Android screens side-by-side
    (e.g., Transfer Progress + Direct Peer Messaging).
    """
    canvas = create_ambient_background(1920, 1080, glow_center=(960, 540), glow_radius=900)
    draw = ImageDraw.Draw(canvas)

    # Top Centered Header
    logo = get_logo()
    if logo:
        logo_small = logo.resize((42, 42), Image.Resampling.LANCZOS)
        canvas.alpha_composite(logo_small, (420, 38))

    font_brand = ImageFont.truetype(FONT_BOLD, 24)
    draw.text((474, 44), "BESIDE FOR ANDROID", fill=TEXT_WHITE, font=font_brand)

    add_rounded_rectangle(draw, [760, 44, 850, 74], radius=15, fill=EMERALD_BG, outline=EMERALD, width=1)
    font_v = ImageFont.truetype(FONT_BOLD, 14)
    draw.text((776, 50), "v0.2.0", fill=TEXT_WHITE, font=font_v)

    # Main Headline
    font_title = ImageFont.truetype(FONT_BOLD, 36)
    font_sub = ImageFont.truetype(FONT_REG, 18)

    bbox_t = font_title.getbbox(title)
    tw = bbox_t[2] - bbox_t[0]
    draw.text(((1920 - tw) // 2, 92), title, fill=TEXT_WHITE, font=font_title)

    bbox_s = font_sub.getbbox(subtitle)
    sw = bbox_s[2] - bbox_s[0]
    draw.text(((1920 - sw) // 2, 140), subtitle, fill=TEXT_MUTED, font=font_sub)

    # Dual Phones placement
    p1_path = os.path.join(ROOT_DIR, "mockups", "android", left_mockup)
    p2_path = os.path.join(ROOT_DIR, "mockups", "android", right_mockup)

    target_h = 780
    if os.path.exists(p1_path) and os.path.exists(p2_path):
        p1 = Image.open(p1_path).convert("RGBA")
        p2 = Image.open(p2_path).convert("RGBA")

        aspect1 = p1.width / p1.height
        w1 = int(target_h * aspect1)
        p1_res = p1.resize((w1, target_h), Image.Resampling.LANCZOS)

        aspect2 = p2.width / p2.height
        w2 = int(target_h * aspect2)
        p2_res = p2.resize((w2, target_h), Image.Resampling.LANCZOS)

        gap = 140
        total_phones_w = w1 + w2 + gap
        start_x = (1920 - total_phones_w) // 2
        py = 185

        # Shadows
        for px, pw in [(start_x, w1), (start_x + w1 + gap, w2)]:
            sh = Image.new("RGBA", (pw + 50, target_h + 50), (0, 0, 0, 0))
            sh_d = ImageDraw.Draw(sh)
            sh_d.rounded_rectangle([15, 15, pw + 35, target_h + 35], radius=40, fill=(0, 0, 0, 180))
            sh = sh.filter(ImageFilter.GaussianBlur(radius=25))
            canvas.alpha_composite(sh, (px - 15, py - 10))

        canvas.alpha_composite(p1_res, (start_x, py))
        canvas.alpha_composite(p2_res, (start_x + w1 + gap, py))

    # Bottom Badges Bar
    badge_font = ImageFont.truetype(FONT_BOLD, 15)
    total_w = sum(badge_font.getbbox(b)[2] - badge_font.getbbox(b)[0] + 50 for b in badges) + (len(badges) - 1) * 20
    cur_x = (1920 - total_w) // 2
    b_y = 1000

    for badge in badges:
        bbox = badge_font.getbbox(badge)
        bw = (bbox[2] - bbox[0]) + 44
        bh = 38
        add_rounded_rectangle(draw, [cur_x, b_y, cur_x + bw, b_y + bh], radius=19,
                              fill=(22, 27, 34, 230), outline=BORDER_COLOR, width=1)
        draw.ellipse([cur_x + 14, b_y + 14, cur_x + 22, b_y + 22], fill=EMERALD)
        draw.text((cur_x + 30, b_y + 8), badge, fill=TEXT_WHITE, font=badge_font)
        cur_x += bw + 20

    os.makedirs(out_dir, exist_ok=True)
    out_path = os.path.join(out_dir, filename)
    canvas.save(out_path, "PNG", optimize=True)
    print(f"Generated Android Dual Card: {out_path} (1920x1080)")


# ==============================================================================
# MAIN BATCH EXECUTION
# ==============================================================================

def main():
    print("================================================================================")
    print("BESIDE SOURCEFORGE PRESENTATION IMAGE GENERATOR (1920x1080 & 512x512)")
    print("================================================================================\n")

    # 1. Project Logos
    print("--- [1/3] Generating 512x512 Project Icons ---")
    generate_project_icon("Windows", "icon_windows_512x512.png", OUTPUT_WIN_DIR)
    generate_project_icon("Android", "icon_android_512x512.png", OUTPUT_DROID_DIR)

    # 2. Windows 1920x1080 Showcase Cards
    print("\n--- [2/3] Generating Windows 1920x1080 Showcase Cards ---")
    generate_windows_card(
        title="Concentric Radar Peer Discovery",
        subtitle="Zero-configuration mDNS discovery maps nearby peers over your local Wi-Fi subnet instantly.",
        badges=["110 MB/s Wire-Speed", "Mutual TLS 1.3 Security", "Zero Cloud Relays", "Bounded 64 KB RAM"],
        screenshot_name="01-home-dark.png",
        filename="01_windows_radar_discovery_1920x1080.png",
        out_dir=OUTPUT_WIN_DIR
    )

    generate_windows_card(
        title="High-Speed Batch File & Folder Transfer",
        subtitle="Wire-speed streaming with bounded memory preserves directory structures and auto-renames duplicates.",
        badges=["Directory Hierarchy Intact", "Bounded 64 KB Buffer", "Never Caches in RAM", "Auto-Rename Collision"],
        screenshot_name="11-file-sharing-dark.png",
        filename="02_windows_transfer_progress_1920x1080.png",
        out_dir=OUTPUT_WIN_DIR
    )

    generate_windows_card(
        title="Zero-Trust Mutual TLS 1.3 & SAS Pairing",
        subtitle="Visual 8-digit Short Authentication String verification prevents MITM attacks on untrusted Wi-Fi.",
        badges=["SPKI Certificate Pinning", "Visual 8-Digit SAS PIN", "MITM Attack Proof", "DPAPI Keystore Protection"],
        screenshot_name="10-device-popup-dark.png",
        filename="03_windows_sas_security_1920x1080.png",
        out_dir=OUTPUT_WIN_DIR
    )

    generate_windows_card(
        title="Native Windows 10/11 Shell Integration & Themes",
        subtitle="File Explorer context menu, actionable WinRT toast notifications, and dark/light mode support.",
        badges=["Explorer 'Send with Beside'", "Actionable WinRT Toasts", "System Tray Minimization", "Dark & Light Themes"],
        screenshot_name="01-home-light.png",
        filename="04_windows_light_theme_1920x1080.png",
        out_dir=OUTPUT_WIN_DIR
    )

    # 3. Android 1920x1080 Showcase Cards
    print("\n--- [3/3] Generating Android 1920x1080 Showcase Cards ---")
    generate_android_single_card(
        title="Direct Local Wi-Fi File Sharing",
        subtitle="High-speed peer-to-peer file transfer between Android and PC with zero cloud relays.",
        feature_items=[
            {
                "title": "Concentric Radar Peer Discovery",
                "desc": "Zero-config mDNS scans nearby Android and PC devices automatically without pairing friction."
            },
            {
                "title": "Wire-Speed Streaming up to 110 MB/s",
                "desc": "Compiled native Rust network engine saturates Wi-Fi 6 links with bounded 64 KB RAM consumption."
            },
            {
                "title": "Zero Cloud, Zero Accounts, Zero Tracking",
                "desc": "Traffic never leaves your local Wi-Fi subnet. No account logins, no telemetry, no analytics."
            }
        ],
        mockup_name="01-1-home-dark.png",
        filename="01_android_radar_home_1920x1080.png",
        out_dir=OUTPUT_DROID_DIR
    )

    generate_android_dual_card(
        title="High-Speed Batch Transfer & LAN Messaging",
        subtitle="Transfer gigabytes of photos, 4K videos, and documents with background WakeLock and instant peer notes.",
        left_mockup="11-file-sharing-dark.png",
        right_mockup="12-chat-and-message-dark.png",
        badges=["Android Share Sheet", "MediaStore Auto-Indexing", "Background WakeLock", "SAF Custom Storage"],
        filename="02_android_batch_transfer_1920x1080.png",
        out_dir=OUTPUT_DROID_DIR
    )

    generate_android_single_card(
        title="Zero-Trust Cryptographic Security",
        subtitle="End-to-end encrypted with mutual TLS 1.3 and hardware-backed Android Keystore.",
        feature_items=[
            {
                "title": "Mutual TLS 1.3 with SPKI Pinning",
                "desc": "Ephemeral device public key certificates ensure strict encryption with zero CA authority reliance."
            },
            {
                "title": "8-Digit Visual SAS Authentication",
                "desc": "Verify numeric Short Authentication Strings across devices to eliminate active MITM attacks."
            },
            {
                "title": "Android Keystore Private Key Protection",
                "desc": "Device private keys are generated and bound to hardware-backed AES-256-GCM secure elements."
            }
        ],
        mockup_name="10-device-popup-dark.png",
        filename="03_android_security_sas_1920x1080.png",
        out_dir=OUTPUT_DROID_DIR
    )

    generate_android_single_card(
        title="Ergonomic UI & Storage Access Framework",
        subtitle="Built for one-handed thumb navigation with full SD card and custom directory support.",
        feature_items=[
            {
                "title": "Storage Access Framework (SAF)",
                "desc": "Choose any custom internal directory or external SD card for received downloads."
            },
            {
                "title": "Automatic MediaStore Indexing",
                "desc": "Received photos and videos appear in your favorite gallery and Google Photos immediately."
            },
            {
                "title": "Adaptive Themes & One-Handed Layout",
                "desc": "Seamless dark and light theme switching with intuitive 4-tab bottom navigation."
            }
        ],
        mockup_name="01-1-home-light.png",
        filename="04_android_light_theme_saf_1920x1080.png",
        out_dir=OUTPUT_DROID_DIR
    )

    print("\n================================================================================")
    print("ALL SOURCEFORGE ASSETS GENERATED SUCCESSFULLY!")
    print(f"Windows Assets: {OUTPUT_WIN_DIR}")
    print(f"Android Assets: {OUTPUT_DROID_DIR}")
    print("================================================================================\n")


if __name__ == "__main__":
    main()
