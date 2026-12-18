import os
import math
from PIL import Image, ImageDraw, ImageFont, ImageFilter

# Directories
ROOT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FACEBOOK_PLATFORM_DIR = os.path.join(ROOT_DIR, 'marketing', 'platforms', 'facebook')
FACEBOOK_ASSETS_DIR = os.path.join(FACEBOOK_PLATFORM_DIR, 'assets')
MARKETING_FB_ASSETS_DIR = FACEBOOK_ASSETS_DIR

os.makedirs(FACEBOOK_ASSETS_DIR, exist_ok=True)

# Theme Tokens
BG_COLOR = (12, 13, 16)           # #0C0D10 Obsidian
SURFACE_COLOR = (22, 24, 29)      # #16181D Card Surface
EMERALD = (34, 197, 94)           # #22C55E
EMERALD_GLOW = (34, 197, 94, 60)
CYAN = (0, 230, 215)              # #00E6D7
WHITE = (255, 255, 255)
SILVER_LIGHT = (226, 232, 240)    # #E2E8F0
SILVER = (148, 163, 184)          # #94A3B8
BORDER_COLOR = (42, 46, 56)       # #2A2E38

# Load Fonts
FONT_BOLD_PATH = 'C:/Windows/Fonts/segoeuib.ttf'
FONT_REGULAR_PATH = 'C:/Windows/Fonts/segoeui.ttf'
FONT_SEMIBOLD_PATH = 'C:/Windows/Fonts/seguisb.ttf'

def get_font(path, size):
    try:
        return ImageFont.truetype(path, size)
    except Exception:
        return ImageFont.load_default()

def create_radial_glow(width, height, center_x, center_y, radius, color_rgb, max_alpha=70):
    """Generate a smooth radial glow overlay."""
    glow = Image.new('RGBA', (width, height), (0, 0, 0, 0))
    draw = ImageDraw.Draw(glow)
    steps = 40
    for i in range(steps, 0, -1):
        current_r = radius * (i / steps)
        alpha = int(max_alpha * (1 - (i / steps)) ** 1.8)
        color = (color_rgb[0], color_rgb[1], color_rgb[2], alpha)
        bbox = [center_x - current_r, center_y - current_r, center_x + current_r, center_y + current_r]
        draw.ellipse(bbox, fill=color)
    return glow.filter(ImageFilter.GaussianBlur(radius=15))

# -------------------------------------------------------------
# 1. FACEBOOK PROFILE PICTURE / LOGO (800 x 800)
# Circular crop safe zone: 800px diameter circle
# Icon occupies ~520px in center (leaving 140px safe margin)
# -------------------------------------------------------------
def generate_profile_logo():
    print("Generating Facebook Profile Logos (800x800)...")
    size = (800, 800)
    img = Image.new('RGBA', size, BG_COLOR + (255,))
    
    # Ambient radial emerald glow in center
    glow = create_radial_glow(800, 800, 400, 400, 320, EMERALD, max_alpha=90)
    img.paste(glow, (0, 0), glow)

    # Load Beside logo mark
    logo_path = os.path.join(ROOT_DIR, 'assets', 'logo.png')
    logo = Image.open(logo_path).convert('RGBA')
    logo = logo.resize((520, 520), Image.Resampling.LANCZOS)

    # Logo drop shadow
    shadow = Image.new('RGBA', (560, 560), (0, 0, 0, 0))
    s_draw = ImageDraw.Draw(shadow)
    s_draw.ellipse([20, 20, 540, 540], fill=(0, 0, 0, 180))
    shadow = shadow.filter(ImageFilter.GaussianBlur(radius=25))
    img.paste(shadow, (120, 130), shadow)

    # Paste Logo
    img.paste(logo, (140, 140), logo)

    # Save Standard Profile Logo
    out1 = os.path.join(FACEBOOK_ASSETS_DIR, 'facebook-profile-logo.png')
    img.save(out1, 'PNG', optimize=True)
    img.save(os.path.join(MARKETING_FB_ASSETS_DIR, 'facebook-profile-logo.png'), 'PNG', optimize=True)
    print(f" -> Saved: {out1}")

    # 1B. Transparent Logo (800x800)
    img_trans = Image.new('RGBA', size, (0, 0, 0, 0))
    logo_trans = logo.resize((600, 600), Image.Resampling.LANCZOS)
    img_trans.paste(logo_trans, (100, 100), logo_trans)
    out_trans = os.path.join(FACEBOOK_ASSETS_DIR, 'facebook-profile-logo-transparent.png')
    img_trans.save(out_trans, 'PNG', optimize=True)
    img_trans.save(os.path.join(MARKETING_FB_ASSETS_DIR, 'facebook-profile-logo-transparent.png'), 'PNG', optimize=True)
    print(f" -> Saved: {out_trans}")

    # 1C. Profile Logo with Brand Logotype Badge (800x800)
    img_badge = Image.new('RGBA', size, BG_COLOR + (255,))
    glow_badge = create_radial_glow(800, 800, 400, 360, 280, EMERALD, max_alpha=80)
    img_badge.paste(glow_badge, (0, 0), glow_badge)
    
    logo_small = logo.resize((380, 380), Image.Resampling.LANCZOS)
    img_badge.paste(logo_small, (210, 140), logo_small)

    b_draw = ImageDraw.Draw(img_badge)
    font_brand = get_font(FONT_BOLD_PATH, 58)
    font_sub = get_font(FONT_SEMIBOLD_PATH, 20)

    # "Beside" text
    b_draw.text((400, 560), "Beside", fill=WHITE, font=font_brand, anchor="mt")
    # "LOCAL SHARING" pill
    b_draw.text((400, 632), "LOCAL-FIRST SHARING", fill=EMERALD, font=font_sub, anchor="mt")

    out_badge = os.path.join(FACEBOOK_ASSETS_DIR, 'facebook-profile-logo-badge.png')
    img_badge.save(out_badge, 'PNG', optimize=True)
    img_badge.save(os.path.join(MARKETING_FB_ASSETS_DIR, 'facebook-profile-logo-badge.png'), 'PNG', optimize=True)
    print(f" -> Saved: {out_badge}")

# -------------------------------------------------------------
# 2. FACEBOOK COVER PHOTO (1640 x 720 px — 2x Retina)
# Desktop crop: 820x312 (crops 24px top/bottom at 1x, 48px at 2x)
# Mobile crop: 640x360 (crops 90px left/right at 1x, 180px at 2x)
# Central Safe Zone: 1280 x 624 px
# -------------------------------------------------------------
def generate_cover_photo():
    print("Generating Facebook Cover Photo (1640x720)...")
    width, height = 1640, 720
    img = Image.new('RGBA', (width, height), BG_COLOR + (255,))

    # Ambient Backglows
    glow_right = create_radial_glow(width, height, 1180, 360, 480, EMERALD, max_alpha=65)
    img.paste(glow_right, (0, 0), glow_right)
    glow_left = create_radial_glow(width, height, 400, 360, 380, CYAN, max_alpha=25)
    img.paste(glow_left, (0, 0), glow_left)

    draw = ImageDraw.Draw(img)

    # Background Matrix Dots
    for x in range(40, width, 40):
        for y in range(40, height, 40):
            draw.ellipse([x, y, x + 2, y + 2], fill=(255, 255, 255, 18))

    # Left Column: Typography & Trust Badges (X: 180px to 760px, inside safe zone)
    font_pill = get_font(FONT_SEMIBOLD_PATH, 16)
    font_title = get_font(FONT_BOLD_PATH, 80)
    font_tagline = get_font(FONT_BOLD_PATH, 32)
    font_subline = get_font(FONT_SEMIBOLD_PATH, 24)
    font_chip = get_font(FONT_SEMIBOLD_PATH, 18)
    font_url = get_font(FONT_BOLD_PATH, 19)
    font_meta = get_font(FONT_REGULAR_PATH, 16)

    # Category Pill
    draw.rounded_rectangle([180, 110, 480, 146], radius=18, fill=(34, 197, 94, 35), outline=(34, 197, 94, 120), width=1)
    draw.ellipse([198, 124, 206, 132], fill=EMERALD)
    draw.text((216, 118), "LOCAL-FIRST PEER SHARING", fill=EMERALD, font=font_pill)

    # Title: Beside
    draw.text((180, 165), "Beside", fill=WHITE, font=font_title)

    # Tagline: Fast. Private. Together.
    draw.text((180, 275), "Fast. Private. Together.", fill=SILVER_LIGHT, font=font_tagline)
    draw.text((180, 322), "Send it. It's there.", fill=EMERALD, font=font_subline)

    # Description sentence
    draw.text((180, 375), "Direct peer-to-peer file & text sharing over local Wi-Fi.", fill=SILVER, font=get_font(FONT_REGULAR_PATH, 20))
    draw.text((180, 405), "Native Rust core • Bounded 64 KB RAM • Mutual TLS 1.3", fill=SILVER, font=get_font(FONT_REGULAR_PATH, 20))

    # Trust Badges (Pills)
    def draw_badge(x, y, text, color):
        bbox = font_chip.getbbox(text)
        w = bbox[2] - bbox[0] + 28
        h = 38
        draw.rounded_rectangle([x, y, x + w, y + h], radius=10, fill=SURFACE_COLOR + (240,), outline=BORDER_COLOR, width=1)
        draw.text((x + 14, y + 8), text, fill=color, font=font_chip)
        return x + w + 12

    cx = 180
    cx = draw_badge(cx, 455, "Zero Cloud", EMERALD)
    cx = draw_badge(cx, 455, "Wire-Speed", CYAN)
    cx = draw_badge(cx, 455, "Zero Accounts", WHITE)

    # SourceForge Release Card (Windows & Android)
    draw.rounded_rectangle([180, 508, 720, 574], radius=12, fill=(15, 23, 42, 230), outline=EMERALD, width=2)
    font_sf_label = get_font(FONT_BOLD_PATH, 12)
    font_sf_links = get_font(FONT_SEMIBOLD_PATH, 15)
    draw.text((196, 514), "OFFICIAL RELEASES ON SOURCEFORGE", fill=(148, 163, 184), font=font_sf_label)
    draw.text((196, 538), "PC: sourceforge.net/projects/beside-windows", fill=(56, 189, 248), font=font_sf_links)
    draw.text((196, 555), "APK: sourceforge.net/projects/beside-android", fill=EMERALD, font=font_sf_links)

    draw.text((180, 584), "Windows 10/11 x64  •  Android 8.0+  •  By Thisma Labs", fill=SILVER, font=font_meta)

    # Right Column: Hero Hardware Showcase
    duo_path = os.path.join(ROOT_DIR, 'assets', 'beside-duo-hero.png')
    duo_img = Image.open(duo_path).convert('RGBA')
    
    # Scale duo hero to fit gracefully on right side (width: 860px)
    aspect = duo_img.height / duo_img.width
    target_w = 840
    target_h = int(target_w * aspect)
    duo_scaled = duo_img.resize((target_w, target_h), Image.Resampling.LANCZOS)

    # Hardware drop shadow
    h_shadow = Image.new('RGBA', (target_w + 60, target_h + 60), (0, 0, 0, 0))
    hs_draw = ImageDraw.Draw(h_shadow)
    hs_draw.rectangle([30, 30, target_w + 30, target_h + 30], fill=(0, 0, 0, 190))
    h_shadow = h_shadow.filter(ImageFilter.GaussianBlur(radius=30))
    img.paste(h_shadow, (740, 110), h_shadow)

    # Paste Hardware Showcase
    img.paste(duo_scaled, (760, 120), duo_scaled)

    # Save Facebook Cover Photo
    out_cover = os.path.join(FACEBOOK_ASSETS_DIR, 'facebook-cover-photo.png')
    img.save(out_cover, 'PNG', optimize=True)
    img.save(os.path.join(MARKETING_FB_ASSETS_DIR, 'facebook-cover-photo.png'), 'PNG', optimize=True)
    print(f" -> Saved: {out_cover}")

# -------------------------------------------------------------
# 3. FACEBOOK COVER PHOTO CLEAN (1640 x 720 px — Minimalist)
# -------------------------------------------------------------
def generate_cover_clean():
    print("Generating Facebook Cover Photo Clean (1640x720)...")
    width, height = 1640, 720
    img = Image.new('RGBA', (width, height), BG_COLOR + (255,))

    glow_center = create_radial_glow(width, height, 820, 360, 520, EMERALD, max_alpha=75)
    img.paste(glow_center, (0, 0), glow_center)

    draw = ImageDraw.Draw(img)

    # Top Brandmark
    logo_path = os.path.join(ROOT_DIR, 'assets', 'logo.png')
    logo = Image.open(logo_path).convert('RGBA').resize((60, 60), Image.Resampling.LANCZOS)
    img.paste(logo, (710, 65), logo)

    font_brand = get_font(FONT_BOLD_PATH, 50)
    draw.text((785, 62), "Beside", fill=WHITE, font=font_brand)

    font_sub = get_font(FONT_SEMIBOLD_PATH, 20)
    draw.text((820, 130), "Fast. Private. Together. — Send it. It's there.", fill=SILVER_LIGHT, font=font_sub, anchor="mt")

    # Center Hardware Showcase
    duo_path = os.path.join(ROOT_DIR, 'assets', 'beside-duo-hero.png')
    duo_img = Image.open(duo_path).convert('RGBA')
    aspect = duo_img.height / duo_img.width
    target_w = 900
    target_h = int(target_w * aspect)
    duo_scaled = duo_img.resize((target_w, target_h), Image.Resampling.LANCZOS)

    img.paste(duo_scaled, ((width - target_w) // 2, 180), duo_scaled)

    # Bottom Trust Badges
    font_footer = get_font(FONT_SEMIBOLD_PATH, 16)
    footer_text = "ZERO CLOUD SERVERS  •  BOUNDED 64 KB RAM  •  MUTUAL TLS 1.3  •  SOURCEFORGE.NET/PROJECTS/BESIDE-WINDOWS"
    draw.text((820, 655), footer_text, fill=EMERALD, font=font_footer, anchor="mt")

    out_clean = os.path.join(FACEBOOK_ASSETS_DIR, 'facebook-cover-photo-clean.png')
    img.save(out_clean, 'PNG', optimize=True)
    img.save(os.path.join(MARKETING_FB_ASSETS_DIR, 'facebook-cover-photo-clean.png'), 'PNG', optimize=True)
    print(f" -> Saved: {out_clean}")

# -------------------------------------------------------------
# 4. FACEBOOK FEED POST IMAGES (1200x630 Landscape & 1080x1080 Square)
# -------------------------------------------------------------
def generate_post_images():
    print("Generating Facebook Feed Post Images...")
    
    # 4A. Landscape Post (1200x630)
    w, h = 1200, 630
    post_land = Image.new('RGBA', (w, h), BG_COLOR + (255,))
    glow_land = create_radial_glow(w, h, 850, 315, 380, EMERALD, max_alpha=70)
    post_land.paste(glow_land, (0, 0), glow_land)

    draw_l = ImageDraw.Draw(post_land)
    font_badge = get_font(FONT_SEMIBOLD_PATH, 14)
    font_h1 = get_font(FONT_BOLD_PATH, 54)
    font_body = get_font(FONT_REGULAR_PATH, 19)
    font_url = get_font(FONT_BOLD_PATH, 16)

    # Badge
    draw_l.rounded_rectangle([70, 70, 310, 102], radius=16, fill=(34, 197, 94, 30), outline=EMERALD, width=1)
    draw_l.text((85, 78), "OFFICIAL RELEASE v0.2.0", fill=EMERALD, font=font_badge)

    # Headline
    draw_l.text((70, 125), "Stop uploading\nto the cloud.", fill=WHITE, font=font_h1)

    # Body
    body_text = (
        "Share files, folders and text directly between\n"
        "Windows PC and Android over local Wi-Fi.\n"
        "Wire-speed streaming with zero cloud servers,\n"
        "zero telemetry, and no account required."
    )
    draw_l.text((70, 275), body_text, fill=SILVER_LIGHT, font=font_body, spacing=6)

    # SourceForge Release Card
    draw_l.rounded_rectangle([70, 422, 530, 488], radius=10, fill=(15, 23, 42), outline=EMERALD, width=1)
    draw_l.text((86, 428), "OFFICIAL RELEASES ON SOURCEFORGE", fill=(148, 163, 184), font=get_font(FONT_BOLD_PATH, 11))
    draw_l.text((86, 448), "PC: sourceforge.net/projects/beside-windows", fill=(56, 189, 248), font=get_font(FONT_SEMIBOLD_PATH, 14))
    draw_l.text((86, 466), "APK: sourceforge.net/projects/beside-android", fill=EMERALD, font=get_font(FONT_SEMIBOLD_PATH, 14))

    draw_l.text((70, 510), "Windows 10/11 • Android 8.0+ • Native Rust Engine", fill=SILVER, font=get_font(FONT_REGULAR_PATH, 15))

    # Right Hero
    duo_path = os.path.join(ROOT_DIR, 'assets', 'beside-duo-hero.png')
    duo_img = Image.open(duo_path).convert('RGBA')
    aspect = duo_img.height / duo_img.width
    tw = 620
    th = int(tw * aspect)
    duo_scaled = duo_img.resize((tw, th), Image.Resampling.LANCZOS)
    post_land.paste(duo_scaled, (560, 140), duo_scaled)

    out_land = os.path.join(FACEBOOK_ASSETS_DIR, 'facebook-post-launch.png')
    post_land.save(out_land, 'PNG', optimize=True)
    post_land.save(os.path.join(MARKETING_FB_ASSETS_DIR, 'facebook-post-launch.png'), 'PNG', optimize=True)
    print(f" -> Saved: {out_land}")

    # 4B. Square Post (1080x1080)
    sw, sh = 1080, 1080
    post_sq = Image.new('RGBA', (sw, sh), BG_COLOR + (255,))
    glow_sq = create_radial_glow(sw, sh, 540, 540, 480, EMERALD, max_alpha=75)
    post_sq.paste(glow_sq, (0, 0), glow_sq)

    draw_s = ImageDraw.Draw(post_sq)
    font_sq_title = get_font(FONT_BOLD_PATH, 60)
    font_sq_tagline = get_font(FONT_BOLD_PATH, 28)
    font_sq_body = get_font(FONT_REGULAR_PATH, 22)
    font_sq_url = get_font(FONT_BOLD_PATH, 20)

    # Top Brandmark
    logo_sq = Image.open(os.path.join(ROOT_DIR, 'assets', 'logo.png')).convert('RGBA').resize((64, 64), Image.Resampling.LANCZOS)
    post_sq.paste(logo_sq, (80, 75), logo_sq)
    draw_s.text((158, 70), "Beside", fill=WHITE, font=font_sq_title)

    # Headline
    draw_s.text((80, 160), "Direct Device-to-Device Sharing", fill=SILVER_LIGHT, font=font_sq_tagline)
    draw_s.text((80, 205), "Windows PC  ⟷  Android over Local Wi-Fi", fill=EMERALD, font=get_font(FONT_SEMIBOLD_PATH, 24))

    # Center Hardware Showcase
    tw_sq = 920
    th_sq = int(tw_sq * aspect)
    duo_sq_scaled = duo_img.resize((tw_sq, th_sq), Image.Resampling.LANCZOS)
    post_sq.paste(duo_sq_scaled, ((sw - tw_sq) // 2, 260), duo_sq_scaled)

    # 4 Feature Pills
    pills = [
        ("Zero Cloud", "Strictly local Wi-Fi"),
        ("Mutual TLS 1.3", "End-to-end encrypted"),
        ("Wire-Speed", "Native Rust core"),
        ("64 KB RAM", "Zero memory swapping")
    ]
    px = 80
    py = 780
    pw = 215
    ph = 80
    for title, subtitle in pills:
        draw_s.rounded_rectangle([px, py, px + pw, py + ph], radius=14, fill=SURFACE_COLOR, outline=BORDER_COLOR, width=1)
        draw_s.text((px + 16, py + 14), title, fill=EMERALD, font=get_font(FONT_BOLD_PATH, 17))
        draw_s.text((px + 16, py + 42), subtitle, fill=SILVER, font=get_font(FONT_REGULAR_PATH, 14))
        px += pw + 18

    # Bottom SourceForge Release Box
    draw_s.rounded_rectangle([80, 895, 1000, 965], radius=12, fill=(15, 23, 42, 240), outline=EMERALD, width=2)
    draw_s.text((540, 905), "OFFICIAL RELEASES ON SOURCEFORGE", fill=(148, 163, 184), font=get_font(FONT_BOLD_PATH, 13), anchor="mt")
    draw_s.text((540, 928), "PC: sourceforge.net/projects/beside-windows   •   APK: sourceforge.net/projects/beside-android", fill=WHITE, font=get_font(FONT_SEMIBOLD_PATH, 16), anchor="mt")

    draw_s.text((540, 985), "Windows 10/11 x64 • Android 8.0+ • Free Download", fill=SILVER, font=get_font(FONT_REGULAR_PATH, 17), anchor="mt")

    out_sq = os.path.join(FACEBOOK_ASSETS_DIR, 'facebook-post-square.png')
    post_sq.save(out_sq, 'PNG', optimize=True)
    post_sq.save(os.path.join(MARKETING_FB_ASSETS_DIR, 'facebook-post-square.png'), 'PNG', optimize=True)
    print(f" -> Saved: {out_sq}")

# -------------------------------------------------------------
# 3B. FACEBOOK COVER PHOTO LIGHT (1640 x 720 px — Crisp Light Theme)
# -------------------------------------------------------------
def generate_cover_light():
    print("Generating Facebook Cover Photo Light (1640x720)...")
    width, height = 1640, 720
    # Clean off-white / light slate base (#F8FAFC)
    img = Image.new('RGBA', (width, height), (248, 250, 252, 255))

    glow_right = create_radial_glow(width, height, 1180, 360, 460, EMERALD, max_alpha=40)
    img.paste(glow_right, (0, 0), glow_right)

    draw = ImageDraw.Draw(img)

    # Grid dots in subtle slate
    for x in range(40, width, 40):
        for y in range(40, height, 40):
            draw.ellipse([x, y, x + 2, y + 2], fill=(203, 213, 225, 120))

    font_pill = get_font(FONT_SEMIBOLD_PATH, 16)
    font_title = get_font(FONT_BOLD_PATH, 80)
    font_tagline = get_font(FONT_BOLD_PATH, 32)
    font_subline = get_font(FONT_SEMIBOLD_PATH, 24)
    font_chip = get_font(FONT_SEMIBOLD_PATH, 18)
    font_url = get_font(FONT_BOLD_PATH, 19)
    font_meta = get_font(FONT_REGULAR_PATH, 16)

    # Pill
    draw.rounded_rectangle([180, 110, 480, 146], radius=18, fill=(34, 197, 94, 25), outline=(34, 197, 94, 180), width=1)
    draw.ellipse([198, 124, 206, 132], fill=EMERALD)
    draw.text((216, 118), "LOCAL-FIRST PEER SHARING", fill=(21, 128, 61), font=font_pill)

    # Title
    draw.text((180, 165), "Beside", fill=(15, 23, 42), font=font_title)

    # Tagline
    draw.text((180, 275), "Fast. Private. Together.", fill=(30, 41, 59), font=font_tagline)
    draw.text((180, 322), "Send it. It's there.", fill=(21, 128, 61), font=font_subline)

    draw.text((180, 375), "Direct peer-to-peer file & text sharing over local Wi-Fi.", fill=(71, 85, 105), font=get_font(FONT_REGULAR_PATH, 20))
    draw.text((180, 405), "Native Rust core • Bounded 64 KB RAM • Mutual TLS 1.3", fill=(71, 85, 105), font=get_font(FONT_REGULAR_PATH, 20))

    # Chips
    def draw_badge_l(x, y, text, color):
        bbox = font_chip.getbbox(text)
        w = bbox[2] - bbox[0] + 28
        h = 38
        draw.rounded_rectangle([x, y, x + w, y + h], radius=10, fill=(255, 255, 255, 240), outline=(203, 213, 225), width=1)
        draw.text((x + 14, y + 8), text, fill=color, font=font_chip)
        return x + w + 12

    cx = 180
    cx = draw_badge_l(cx, 455, "Zero Cloud", (21, 128, 61))
    cx = draw_badge_l(cx, 455, "Wire-Speed", (14, 116, 144))
    cx = draw_badge_l(cx, 455, "Zero Accounts", (51, 65, 85))

    # SourceForge Button (Light Mode)
    draw.rounded_rectangle([180, 508, 720, 574], radius=12, fill=(255, 255, 255, 255), outline=EMERALD, width=2)
    draw.text((196, 514), "OFFICIAL RELEASES ON SOURCEFORGE", fill=(71, 85, 105), font=get_font(FONT_BOLD_PATH, 12))
    draw.text((196, 538), "PC: sourceforge.net/projects/beside-windows", fill=(14, 116, 144), font=get_font(FONT_SEMIBOLD_PATH, 15))
    draw.text((196, 555), "APK: sourceforge.net/projects/beside-android", fill=(21, 128, 61), font=get_font(FONT_SEMIBOLD_PATH, 15))

    draw.text((180, 584), "Windows 10/11 x64  •  Android 8.0+  •  By Thisma Labs", fill=(100, 116, 139), font=font_meta)

    # Duo Light Hero
    duo_path = os.path.join(ROOT_DIR, 'assets', 'beside-duo-hero-light.png')
    duo_img = Image.open(duo_path).convert('RGBA')
    aspect = duo_img.height / duo_img.width
    target_w = 840
    target_h = int(target_w * aspect)
    duo_scaled = duo_img.resize((target_w, target_h), Image.Resampling.LANCZOS)

    # Shadow
    h_shadow = Image.new('RGBA', (target_w + 60, target_h + 60), (0, 0, 0, 0))
    hs_draw = ImageDraw.Draw(h_shadow)
    hs_draw.rectangle([30, 30, target_w + 30, target_h + 30], fill=(0, 0, 0, 80))
    h_shadow = h_shadow.filter(ImageFilter.GaussianBlur(radius=30))
    img.paste(h_shadow, (740, 110), h_shadow)

    img.paste(duo_scaled, (760, 120), duo_scaled)

    out_light = os.path.join(FACEBOOK_ASSETS_DIR, 'facebook-cover-photo-light.png')
    img.save(out_light, 'PNG', optimize=True)
    img.save(os.path.join(MARKETING_FB_ASSETS_DIR, 'facebook-cover-photo-light.png'), 'PNG', optimize=True)
    print(f" -> Saved: {out_light}")

if __name__ == '__main__':
    generate_profile_logo()
    generate_cover_photo()
    generate_cover_clean()
    generate_cover_light()
    generate_post_images()
    print("All Facebook assets successfully generated!")
