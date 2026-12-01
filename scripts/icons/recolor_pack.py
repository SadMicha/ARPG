"""Build the game's icons from the dobo_ui "Fantasy RPG UI" pack (kept outside the repo).

Every icon gets the same treatment so the set reads as one style with the UI:
  1. take the pack's PLAIN icon (no outline), recolor its white parts with a palette gradient
     (already-colored art is kept),
  2. scale it evenly by visual area (never stretched) and center it on a square canvas,
  3. draw OUR outline: a fixed-width round ink border (holes filled) + a hard ink drop shadow.
Icons the pack lacks (crown, lantern, hammer, boots) come from assets/icons/_own/ and get the same outline.

Usage:
  python scripts/icons/recolor_pack.py            # preview sheet only -> assets/ui/preview/icons.png
  python scripts/icons/recolor_pack.py --write    # also write assets/icons/<Name>.png (256x256)
Set DOBO_UI to the pack folder if it is not at the default path.
"""

import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageFont

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
PACK = os.environ.get("DOBO_UI", r"D:\workspace\Roblox\Assets\Fantasy_RPG_UI_doboui")
PLAIN = os.path.join(PACK, "Icons", "Icons", "256px")
OWN = os.path.join(ROOT, "assets", "icons", "_own")
OUT = os.path.join(ROOT, "assets", "icons")
PREVIEW = os.path.join(ROOT, "assets", "ui", "preview", "icons.png")

SIZE = 256  # output canvas
OUTLINE = 13  # ink border, px at SIZE
DROP = 7  # ink drop shadow, px at SIZE
AREA = 0.8  # icon's sqrt(w*h) as a fraction of the free canvas (equal visual weight)
INK = (27, 31, 59)

# name -> (pack icon number, gradient base color or None to keep the pack's colors)
# A tuple ("own", file) uses our own art from assets/icons/_own/.
ICONS = {
    "IconBag": (44, "#C98A4B"),
    "IconLock": (24, "#8C7BFF"),
    "IconGold": (79, None),
    "IconPower": (("own", "IconPower.png"), None),
    "IconFlag": (1, None),
    "IconSpark": (33, "#3DF2FF"),
    "IconMap": (75, None),
    "IconHero": (("own", "IconHero.png"), None),
    "IconStash": (69, "#E0A458"),
    "IconBoard": (23, "#FFC21F"),
    "IconForge": (39, "#9AA3C7"),
    "IconShop": (36, "#FF5FA8"),
    "IconDaily": (47, "#2EC4B6"),  # Daily Goals: the quest banner
    "IconChat": (9, "#F3F5F9"),
    "ChatHelp": (11, None),
    "ChatGo": (85, "#3FD16A"),
    "ChatWait": (22, "#AEB3D6"),
    "ChatNice": (53, "#FFD23F"),
    "ChatThanks": (("own", "ChatThanks.png"), None),
    "ChatBoss": (59, "#C9B8FF"),
    "IconCrown": (("own", "IconCrown.png"), None),
    "IconLantern": (("own", "IconLantern.png"), None),
    # Emoji replacements (UI/Glyphs.ImageKey). Skills are the player's: Player Cyan.
    "IconGift": (49, "#FF6B7A"),
    "IconTrophy": (("own", "IconTrophy.png"), None),
    "IconMedal2": (("own", "IconMedal2.png"), None),
    "IconMedal3": (("own", "IconMedal3.png"), None),
    "IconCrack": (("own", "IconCrack.png"), None),
    "IconEquipBest": (("own", "IconEquipBest.png"), None),
    "IconFounder": (("own", "IconFounder.png"), None),
    "IconCheck": (2, None),
    "IconUnlock": (21, None),
    "IconHeart": (81, None),
    "IconPortal": (77, None),
    "IconSparkle": (("own", "IconSparkle.png"), None),
    "IconParty": (16, "#B69CFF"),
    "IconSettings": (18, "#DDE3F0"),
    "IconSword": (54, "#DDE3F0"),
    "IconGem": (78, None),
    "IconHand": (("own", "IconHand.png"), "#3DF2FF"),
    "IconArrowLeft": (90, "#F3F5F9"),
    "IconArrowRight": (89, "#F3F5F9"),
    "IconHelmet": (63, "#DDE3F0"),
    "IconArmor": (66, "#DDE3F0"),
    "IconGloves": (41, "#C98A4B"),
    "IconBoots": (("own", "IconBoots.png"), "#C98A4B"),
    "IconAmulet": (43, "#DDE3F0"),
    "CatOutfit": (("own", "CatOutfit.png"), None),
    "CatEmote": (("own", "CatEmote.png"), None),
    "CatNameplate": (("own", "CatNameplate.png"), None),
    "CatTitle": (52, "#B69CFF"),
    "CatBack": (35, "#FFC21F"),
    "CatFrame": (("own", "CatFrame.png"), None),
    "CatFollower": (32, "#B69CFF"),
    "CatSpotlight": (67, "#FFF0B3"),
    "CatBadge": (31, "#FF8AD8"),
    "SkillHammer": (("own", "IconHammer.png"), "#3DF2FF"),
    "SkillLeap": (60, "#3DF2FF"),
    "SkillAnvil": (("own", "SkillAnvil.png"), "#3DF2FF"),
    "SkillStorm": (("own", "SkillStorm.png"), "#3DF2FF"),
    "SkillWrench": (15, "#3DF2FF"),
    "SkillTurret": (("own", "SkillTurret.png"), "#3DF2FF"),
    "SkillMine": (("own", "SkillMine.png"), "#3DF2FF"),
    "SkillGizmo": (("own", "SkillGizmo.png"), "#3DF2FF"),
    "SkillBow": (68, "#3DF2FF"),
    "SkillRain": (("own", "SkillRain.png"), "#3DF2FF"),
    "SkillHop": (("own", "SkillHop.png"), "#3DF2FF"),
    "SkillStars": (("own", "SkillStars.png"), "#3DF2FF"),
    "SkillDodge": (51, "#3DF2FF"),
    "TwistBigOnes": (("own", "TwistBigOnes.png"), None),
    "TwistZoomies": (("own", "TwistZoomies.png"), None),
    "TwistPopcorn": (("own", "TwistPopcorn.png"), None),
}


def hexc(h):
    return tuple(int(h[i : i + 2], 16) for i in (1, 3, 5))


def lerp(a, b, t):
    return tuple(round(a[i] + (b[i] - a[i]) * t) for i in range(3))


def recolor(im, color):
    """White/grey parts -> vertical gradient of `color` (light top with a soft sheen); keeps color art."""
    c = hexc(color)
    top, bot = lerp(c, (255, 255, 255), 0.45), lerp(c, (0, 0, 0), 0.2)
    w, h = im.size
    px = im.load()
    box = im.getbbox() or (0, 0, w, h)
    y0, y1 = box[1], max(box[1] + 1, box[3] - 1)
    for y in range(h):
        t = min(1, max(0, (y - y0) / (y1 - y0)))
        g = lerp(top, c, t * 2) if t < 0.5 else lerp(c, bot, (t - 0.5) * 2)
        if t < 0.35:
            g = lerp(g, (255, 255, 255), 0.25 * (1 - t / 0.35))
        for x in range(w):
            r, gg, b, a = px[x, y]
            if a == 0 or max(r, gg, b) - min(r, gg, b) > 40:
                continue
            px[x, y] = lerp(INK, g, (r + gg + b) / 765) + (a,)
    return im


def fit(im):
    """Scale evenly so every icon has the same visual area, capped to the free canvas; center it."""
    im = im.crop(im.getbbox())
    free = SIZE - 2 * (OUTLINE + 2) - DROP
    k = AREA * free / (im.width * im.height) ** 0.5
    k = min(k, free / im.width, free / im.height)
    im = im.resize((max(1, round(im.width * k)), max(1, round(im.height * k))), Image.LANCZOS)
    canvas = Image.new("RGBA", (SIZE, SIZE))
    canvas.alpha_composite(im, ((SIZE - im.width) // 2, (SIZE - DROP - im.height) // 2))
    return canvas


def outline_mask(alpha):
    """Round dilation of the shape by OUTLINE px with interior holes filled (antialiased)."""
    solid = alpha.point(lambda v: 255 if v > 24 else 0)
    sigma = OUTLINE / 2
    grown = solid.filter(ImageFilter.GaussianBlur(sigma)).point(lambda v: 255 if v > 6 else 0)
    # fill holes: flood the outside from a corner, everything not reached is inside
    flood = grown.copy()
    ImageDraw.floodfill(flood, (0, 0), 128)
    filled = flood.point(lambda v: 0 if v == 128 else 255)
    return filled.filter(ImageFilter.GaussianBlur(0.8))


def build(spec, color):
    if isinstance(spec, tuple):
        src = Image.open(os.path.join(OWN, spec[1])).convert("RGBA")
        if color:
            src = recolor(src, color)
    else:
        src = Image.open(os.path.join(PLAIN, f"Icon{spec}_256px.png")).convert("RGBA")
        if color:
            src = recolor(src, color)
    icon = fit(src)
    mask = outline_mask(icon.getchannel("A"))
    ink = Image.new("RGBA", (SIZE, SIZE), INK + (255,))
    out = Image.new("RGBA", (SIZE, SIZE))
    drop = Image.new("RGBA", (SIZE, SIZE))
    drop.paste(ink, (0, DROP), mask)
    out.alpha_composite(drop)
    border = Image.new("RGBA", (SIZE, SIZE))
    border.paste(ink, (0, 0), mask)
    out.alpha_composite(border)
    out.alpha_composite(icon)
    return out


def sheet(items):
    font_path = os.path.join(ROOT, "scripts", "ui", ".fonts", "FredokaOne-Regular.ttf")
    font = ImageFont.truetype(font_path, 18) if os.path.exists(font_path) else ImageFont.load_default()
    cols, cell = 11, 124
    rows = (len(items) + cols - 1) // cols
    img = Image.new("RGBA", (cols * cell, rows * (cell + 26)), (35, 42, 82, 255))
    d = ImageDraw.Draw(img)
    for i, (name, im) in enumerate(items):
        x, y = (i % cols) * cell, (i // cols) * (cell + 26)
        img.alpha_composite(im.resize((112, 112), Image.LANCZOS), (x + 6, y + 6))
        d.text((x + 6, y + 122), name.replace("Icon", "").replace("Chat", "Chat "), font=font, fill="white")
    return img


def main():
    write = "--write" in sys.argv
    if not os.path.isdir(PLAIN):
        sys.exit(f"icon pack not found: {PLAIN} (set DOBO_UI)")
    built = []
    for name, (spec, color) in ICONS.items():
        im = build(spec, color)
        built.append((name, im))
        if write:
            im.save(os.path.join(OUT, f"{name}.png"))
    os.makedirs(os.path.dirname(PREVIEW), exist_ok=True)
    sheet(built).save(PREVIEW)
    print(f"{len(built)} icons -> {os.path.relpath(PREVIEW, ROOT)}" + (" and assets/icons/" if write else " (preview only)"))


if __name__ == "__main__":
    main()
