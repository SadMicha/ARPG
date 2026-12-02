"""Draws the core UI icon set (06 §8): flat, 2-tone, thick Ink outline, 128 x 128, transparent.

    python scripts/icons/make_icons.py            # writes assets/icons/<Key>.png + _sheet.png
    python scripts/icons/make_icons.py IconBag    # only the named icons

Keys match AssetIds.Images. Shapes are authored on a 128 grid and rendered at 4x, then downsampled.
Every icon is one or more "blobs": a union of primitives with a fill, an optional darker shade
region (the 2nd tone), and an Ink outline grown outward from the union. Needs Pillow only.
Upload the PNGs (Studio MCP upload_image or the Creator Hub) and paste the ids into AssetIds.Images.
"""

import math
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SS = 4  # supersampling
N = 128
S = N * SS
OUTLINE = 3.2  # Ink outline width in 128-space

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
OUT = os.path.join(ROOT, "assets", "icons")


def hexc(h):
    h = h.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16), 255)


# Palette (src/shared/Config/Palette.luau). Reserved colors only where they mean their thing.
INK = hexc("#1B1F3B")
WHITE = hexc("#FFFFFF")
CLOUD = hexc("#D8DDF0")  # shade for white
GOLD, GOLD_D = hexc("#FFD23F"), hexc("#E8A400")  # Gold currency only
PURPLE, PURPLE_D = hexc("#9B5CFF"), hexc("#7442DB")  # Elite crown only
CYAN, CYAN_D = hexc("#3DF2FF"), hexc("#17B9D6")  # "you": hero, your skills
RED, RED_D = hexc("#FF2E43"), hexc("#D01A33")  # danger: boss
INDIGO, INDIGO_D = hexc("#5A4BFF"), hexc("#3E30CC")  # UI accent
LAVENDER, LAVENDER_D = hexc("#F4F2FF"), hexc("#C9C2FF")
PINK, PINK_D = hexc("#E8459B"), hexc("#B92E78")  # shop header
TEAL, TEAL_D = hexc("#1FB5A4"), hexc("#168A7E")  # gift teal
BROWN, BROWN_D, BROWN_L = hexc("#C9803F"), hexc("#9A5A2B"), hexc("#E3A266")
WOOD, WOOD_D = hexc("#B9773E"), hexc("#8C5328")
STEEL, STEEL_D = hexc("#C2C7E0"), hexc("#8A8FB0")
IRON, IRON_D = hexc("#7A80A8"), hexc("#555A80")
PARCH, PARCH_D = hexc("#FFF6E3"), hexc("#EAD7AE")
SEA = hexc("#2EC4B6")
LANTERN, LANTERN_D = hexc("#FFE6A0"), hexc("#E8B84A")


def sc(v):
    return v * SS


class Icon:
    def __init__(self):
        self.img = Image.new("RGBA", (S, S), (0, 0, 0, 0))

    # -- masks -------------------------------------------------------------------------
    @staticmethod
    def _prim(d, p):
        kind = p[0]
        if kind == "rect":
            x0, y0, x1, y1, r = p[1:6]
            corners = p[6] if len(p) > 6 else None
            d.rounded_rectangle(
                [sc(x0), sc(y0), sc(x1), sc(y1)], radius=sc(r), fill=255, corners=corners
            )
        elif kind == "ell":
            x0, y0, x1, y1 = p[1:5]
            d.ellipse([sc(x0), sc(y0), sc(x1), sc(y1)], fill=255)
        elif kind == "circ":
            cx, cy, r = p[1:4]
            d.ellipse([sc(cx - r), sc(cy - r), sc(cx + r), sc(cy + r)], fill=255)
        elif kind == "poly":
            d.polygon([(sc(x), sc(y)) for x, y in p[1]], fill=255)
        elif kind == "star":
            cx, cy, ro, ri, n = p[1:6]
            rot = p[6] if len(p) > 6 else -90
            pts = []
            for i in range(n * 2):
                a = math.radians(rot + i * 180 / n)
                r = ro if i % 2 == 0 else ri
                pts.append((sc(cx + r * math.cos(a)), sc(cy + r * math.sin(a))))
            d.polygon(pts, fill=255)
        elif kind == "line":
            pts, w = p[1], p[2]
            spts = [(sc(x), sc(y)) for x, y in pts]
            d.line(spts, fill=255, width=int(sc(w)), joint="curve")
            for x, y in spts:
                rr = sc(w) / 2
                d.ellipse([x - rr, y - rr, x + rr, y + rr], fill=255)
        elif kind == "arc":
            # ("arc", cx, cy, r, a0, a1, w): a thick round-capped arc, angles in degrees
            cx, cy, r, a0, a1, w = p[1:7]
            steps = 24
            pts = [
                (cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / steps)),
                 cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / steps)))
                for i in range(steps + 1)
            ]
            Icon._prim(d, ("line", pts, w))
        else:
            raise ValueError(kind)

    @staticmethod
    def mask(prims):
        m = Image.new("L", (S, S), 0)
        d = ImageDraw.Draw(m)
        for p in prims:
            Icon._prim(d, p)
        return m

    @staticmethod
    def region(spec):
        m = Image.new("L", (S, S), 0)
        d = ImageDraw.Draw(m)
        kind = spec[0]
        if kind == "below":
            d.rectangle([0, sc(spec[1]), S, S], fill=255)
        elif kind == "above":
            d.rectangle([0, 0, S, sc(spec[1])], fill=255)
        elif kind == "right":
            d.rectangle([sc(spec[1]), 0, S, S], fill=255)
        elif kind == "left":
            d.rectangle([0, 0, sc(spec[1]), S], fill=255)
        elif kind == "diag":  # x + y > c (lower right)
            c = sc(spec[1])
            d.polygon([(c, 0), (S * 2, 0), (S * 2, S * 2), (0, S * 2), (0, c)], fill=255)
        elif kind == "poly":
            d.polygon([(sc(x), sc(y)) for x, y in spec[1]], fill=255)
        else:
            raise ValueError(kind)
        return m

    @staticmethod
    def grow(m, width):
        """Round dilation by `width` (128-space) with a soft edge, via blur + threshold."""
        if width <= 0:
            return m
        r = sc(width)
        sigma = r / 2.2
        b = m.filter(ImageFilter.GaussianBlur(sigma))
        # At distance r outside a straight edge the blur is ~1.4% of 255; ramp around there.
        return b.point(lambda v: 0 if v < 2 else (255 if v > 10 else int((v - 2) * 255 / 8)))

    # -- drawing -----------------------------------------------------------------------
    def paint(self, m, color):
        layer = Image.new("RGBA", (S, S), color)
        layer.putalpha(ImageChops.multiply(m, Image.new("L", (S, S), color[3])))
        self.img = Image.alpha_composite(self.img, layer)

    def blob(self, prims, fill, shade=None, region=None, outline=OUTLINE):
        m = self.mask(prims)
        if outline:
            self.paint(self.grow(m, outline), INK)
        self.paint(m, fill)
        if shade is not None and region is not None:
            self.paint(ImageChops.multiply(m, self.region(region)), shade)
        return m

    def flat(self, prims, color):
        """Fill without an outline (highlights, ink details)."""
        self.paint(self.mask(prims), color)

    def final(self):
        return self.img.resize((N, N), Image.LANCZOS)


# --------------------------------------------------------------------------------------
# Shared pieces


def bubble(ic, fill, shade):
    """Speech bubble used by every chat icon (same silhouette = same family)."""
    ic.blob(
        [("rect", 8, 12, 120, 94, 36), ("poly", [(30, 80), (60, 86), (20, 120)])],
        fill,
        shade,
        ("below", 76),
    )


def highlight(ic, x, y, w, h):
    ic.flat([("ell", x, y, x + w, y + h)], (255, 255, 255, 150))


# --------------------------------------------------------------------------------------
# Icons


def icon_bag(ic):
    ic.blob([("arc", 64, 38, 20, 180, 360, 9)], BROWN_D)
    ic.blob([("rect", 20, 32, 108, 120, 26)], BROWN, BROWN_D, ("right", 84))
    ic.blob([("rect", 36, 72, 92, 112, 12)], BROWN_L, BROWN, ("below", 102))
    ic.blob([("rect", 32, 54, 96, 78, 12)], BROWN_D)
    ic.blob([("rect", 57, 70, 71, 88, 4)], STEEL, STEEL_D, ("below", 81))
    highlight(ic, 30, 40, 22, 10)


def icon_crown(ic):
    ic.blob(
        [("poly", [(12, 40), (40, 66), (64, 22), (88, 66), (116, 40), (106, 104), (22, 104)])],
        PURPLE,
        PURPLE_D,
        ("below", 82),
    )
    ic.blob([("rect", 18, 86, 110, 110, 8)], PURPLE_D)
    for x, y in ((12, 38), (64, 20), (116, 38)):
        ic.blob([("circ", x, y, 8)], WHITE)
    ic.blob([("poly", [(64, 88), (72, 98), (64, 108), (56, 98)])], WHITE)


def icon_lock(ic):
    ic.blob([("arc", 64, 52, 24, 180, 360, 12), ("line", [(40, 52), (40, 62)], 12),
             ("line", [(88, 52), (88, 62)], 12)], STEEL, STEEL_D, ("right", 84))
    ic.blob([("rect", 20, 56, 108, 120, 16)], INDIGO, INDIGO_D, ("below", 100))
    ic.flat([("circ", 64, 80, 9), ("poly", [(58, 82), (70, 82), (73, 104), (55, 104)])], INK)
    highlight(ic, 28, 62, 26, 9)


def icon_gold(ic):
    ic.blob([("circ", 64, 64, 54)], GOLD, GOLD_D, ("diag", 140))
    ic.blob([("circ", 64, 64, 38)], GOLD, None, None, outline=2.4)
    ic.blob([("poly", [(64, 36), (82, 64), (64, 92), (46, 64)])], GOLD_D, None, None, outline=2.4)
    highlight(ic, 26, 26, 22, 14)


def icon_power(ic):
    ic.blob(
        [("poly", [(80, 6), (24, 72), (58, 72), (44, 122), (104, 50), (70, 50), (90, 6)])],
        WHITE,
        LAVENDER_D,
        ("diag", 136),
    )


def icon_flag(ic):
    ic.blob([("rect", 20, 14, 32, 122, 6)], WOOD, WOOD_D, ("right", 27))
    ic.blob(
        [("poly", [(32, 18), (112, 26), (94, 48), (114, 72), (32, 68)])],
        INDIGO,
        INDIGO_D,
        ("below", 56),
    )
    ic.blob([("circ", 26, 12, 9)], BROWN_L)
    ic.blob([("star", 64, 44, 15, 6.5, 5)], WHITE, None, None, outline=2.4)


def icon_spark(ic):
    ic.blob([("star", 60, 68, 52, 15, 4)], CYAN, CYAN_D, ("diag", 128))
    ic.flat([("circ", 60, 68, 9)], WHITE)
    ic.blob([("star", 102, 24, 18, 6, 4)], WHITE)


def icon_map(ic):
    panels = [
        [(8, 26), (44, 14), (44, 102), (8, 114)],
        [(44, 14), (84, 26), (84, 114), (44, 102)],
        [(84, 26), (120, 14), (120, 102), (84, 114)],
    ]
    m = ic.mask([("poly", p) for p in panels])
    ic.paint(ic.grow(m, OUTLINE), INK)
    for i, p in enumerate(panels):
        ic.paint(ic.mask([("poly", p)]), PARCH_D if i == 1 else PARCH)
    ic.flat([("line", [(44, 14), (44, 102)], 2.4), ("line", [(84, 26), (84, 114)], 2.4)], INK)
    ic.blob([("ell", 14, 34, 38, 54)], SEA, None, None, outline=2.4)
    for x, y in ((22, 92), (34, 84), (46, 78), (58, 76), (70, 72), (80, 64)):
        ic.flat([("circ", x, y, 3.2)], INK)
    ic.blob([("poly", [(86, 46), (110, 46), (98, 66)]), ("circ", 98, 40, 13)], INDIGO, INDIGO_D,
            ("right", 102))
    ic.flat([("circ", 98, 40, 5)], WHITE)


def icon_hero(ic):
    ic.blob([("rect", 16, 78, 112, 120, 26, (True, True, False, False)), ("rect", 16, 100, 112, 120, 8)],
            CYAN, CYAN_D, ("right", 84))
    ic.blob([("circ", 64, 42, 30)], CYAN, CYAN_D, ("diag", 124))
    ic.blob([("star", 64, 99, 12, 5.5, 5)], WHITE, None, None, outline=2.4)
    highlight(ic, 44, 26, 18, 10)


def icon_stash(ic):
    ic.blob([("rect", 12, 20, 116, 64, 22, (True, True, False, False))], WOOD, WOOD_D, ("below", 50))
    ic.blob([("rect", 12, 60, 116, 118, 8)], WOOD, WOOD_D, ("below", 100))
    for x in (26, 90):
        ic.blob([("rect", x, 20, x + 12, 118, 3)], STEEL, STEEL_D, ("below", 100), outline=2.4)
    ic.blob([("rect", 50, 48, 78, 80, 6)], STEEL, STEEL_D, ("below", 70))
    ic.flat([("circ", 64, 60, 4), ("rect", 62, 60, 66, 72, 2)], INK)
    highlight(ic, 40, 26, 16, 7)


def icon_board(ic):
    for x in (24, 92):
        ic.blob([("rect", x, 90, x + 12, 124, 4)], WOOD_D)
    ic.blob([("rect", 8, 10, 120, 100, 12)], WOOD, WOOD_D, ("below", 86))
    ic.blob([("rect", 18, 20, 110, 90, 6)], WOOD_D, None, None, outline=2.4)
    ic.blob([("poly", [(24, 30), (60, 26), (64, 78), (28, 82)])], PARCH, PARCH_D, ("below", 68), outline=2.4)
    ic.blob([("poly", [(68, 28), (104, 32), (100, 70), (66, 66)])], WHITE, CLOUD, ("below", 58), outline=2.4)
    for y in (44, 54, 64):
        ic.flat([("line", [(34, y - 1), (54, y - 3)], 3)], INK)
    for y in (44, 54):
        ic.flat([("line", [(76, y - 3), (94, y - 1)], 3)], INK)
    ic.blob([("circ", 42, 30, 5)], PINK, None, None, outline=2)
    ic.blob([("circ", 86, 32, 5)], INDIGO, None, None, outline=2)


def icon_forge(ic):
    # Anvil: horn on the left, wide top, waist, foot.
    ic.blob(
        [("poly", [(6, 38), (34, 36), (36, 34), (116, 34), (116, 58), (90, 62), (80, 80),
                   (100, 96), (100, 116), (28, 116), (28, 96), (48, 80), (40, 62), (32, 60)])],
        IRON,
        IRON_D,
        ("below", 62),
    )
    ic.flat([("poly", [(36, 34), (116, 34), (116, 42), (36, 42)])], STEEL)
    ic.blob([("star", 50, 16, 12, 4, 4)], WHITE, outline=2.4)
    ic.blob([("star", 78, 12, 8, 3, 4)], WHITE, outline=2.2)
    ic.blob([("star", 100, 20, 10, 3.5, 4)], WHITE, outline=2.4)


def icon_shop(ic):
    ic.blob([("arc", 64, 42, 20, 180, 360, 7)], WHITE)
    ic.blob([("poly", [(20, 40), (108, 40), (116, 120), (12, 120)])], PINK, PINK_D, ("right", 86))
    ic.blob([("poly", [(64, 60), (82, 80), (64, 102), (46, 80)])], WHITE, CLOUD, ("right", 64))
    for x in (40, 88):
        ic.flat([("circ", x, 52, 4)], INK)


def icon_daily(ic):
    ic.blob([("rect", 12, 22, 116, 118, 14)], WHITE, CLOUD, ("below", 104))
    ic.blob([("rect", 12, 22, 116, 50, 14, (True, True, False, False))], INDIGO, INDIGO_D, ("below", 42))
    for x in (38, 90):
        ic.blob([("rect", x - 6, 8, x + 6, 34, 6)], STEEL, STEEL_D, ("right", x))
    ic.blob([("line", [(38, 80), (56, 98), (92, 62)], 9)], INDIGO)


def icon_chat(ic):
    bubble(ic, WHITE, CLOUD)
    for x in (40, 64, 88):
        ic.flat([("circ", x, 52, 8)], INK)


def chat_help(ic):
    bubble(ic, PINK, PINK_D)
    ic.blob([("rect", 56, 24, 72, 62, 8), ("circ", 64, 75, 9)], WHITE)


def chat_go(ic):
    bubble(ic, INDIGO, INDIGO_D)
    ic.blob([("poly", [(34, 44), (60, 44), (60, 28), (94, 53), (60, 78), (60, 62), (34, 62)])], WHITE)


def chat_wait(ic):
    bubble(ic, STEEL_D, IRON)
    ic.blob([("rect", 44, 30, 58, 76, 5), ("rect", 70, 30, 84, 76, 5)], WHITE)


def chat_nice(ic):
    bubble(ic, TEAL, TEAL_D)
    ic.blob(
        [("rect", 48, 46, 86, 80, 10), ("rect", 54, 22, 68, 54, 7), ("rect", 34, 46, 46, 80, 4)],
        WHITE,
    )
    ic.flat([("line", [(60, 58), (84, 58)], 2.4), ("line", [(60, 68), (84, 68)], 2.4)], INK)


def chat_thanks(ic):
    bubble(ic, WHITE, CLOUD)
    ic.blob([("circ", 51, 44, 15), ("circ", 77, 44, 15), ("poly", [(37, 50), (91, 50), (64, 80)])], PINK,
            PINK_D, ("diag", 128))
    highlight(ic, 42, 36, 10, 7)


def chat_boss(ic):
    bubble(ic, RED, RED_D)
    ic.blob([("circ", 64, 46, 23), ("rect", 50, 50, 78, 78, 7)], WHITE, CLOUD, ("below", 66))
    ic.flat([("circ", 55, 48, 7), ("circ", 73, 48, 7), ("poly", [(64, 56), (68, 63), (60, 63)])], INK)
    ic.flat([("line", [(59, 70), (59, 78)], 2.4), ("line", [(69, 70), (69, 78)], 2.4)], INK)


def icon_lantern(ic):
    ic.blob([("arc", 64, 22, 12, 180, 360, 6)], IRON)
    ic.blob([("rect", 36, 18, 92, 32, 6)], IRON, IRON_D, ("below", 26))
    ic.blob([("rect", 30, 30, 98, 104, 22)], LANTERN, LANTERN_D, ("right", 76))
    ic.flat([("line", [(64, 34), (64, 100)], 2.4), ("line", [(44, 36), (40, 98)], 2.4),
             ("line", [(84, 36), (88, 98)], 2.4)], INK)
    ic.blob([("rect", 36, 102, 92, 118, 6)], IRON, IRON_D, ("below", 111))
    highlight(ic, 42, 42, 12, 26)


ICONS = {
    "IconBag": icon_bag,
    "IconCrown": icon_crown,
    "IconLock": icon_lock,
    "IconGold": icon_gold,
    "IconPower": icon_power,
    "IconFlag": icon_flag,
    "IconSpark": icon_spark,
    "IconMap": icon_map,
    "IconHero": icon_hero,
    "IconStash": icon_stash,
    "IconBoard": icon_board,
    "IconForge": icon_forge,
    "IconShop": icon_shop,
    "IconDaily": icon_daily,
    "IconChat": icon_chat,
    "IconLantern": icon_lantern,
    "ChatHelp": chat_help,
    "ChatGo": chat_go,
    "ChatWait": chat_wait,
    "ChatNice": chat_nice,
    "ChatThanks": chat_thanks,
    "ChatBoss": chat_boss,
}


def sheet(images):
    """Review sheet: every icon at 128 and at 48 (the phone touch size) on a dark and a light strip."""
    cols = 6
    rows = math.ceil(len(images) / cols)
    cell = 150
    out = Image.new("RGBA", (cols * cell, rows * cell * 2), hexc("#262B55"))
    light = Image.new("RGBA", (cols * cell, rows * cell), hexc("#FFF6E3"))
    out.paste(light, (0, rows * cell))
    for i, (_, im) in enumerate(images):
        x, y = (i % cols) * cell, (i // cols) * cell
        out.alpha_composite(im, (x + 11, y + 11))
        small = im.resize((48, 48), Image.LANCZOS)
        out.alpha_composite(small, (x + 51, rows * cell + y + 51))
    return out


def main():
    os.makedirs(OUT, exist_ok=True)
    names = sys.argv[1:] or list(ICONS)
    done = []
    for name in names:
        ic = Icon()
        ICONS[name](ic)
        im = ic.final()
        im.save(os.path.join(OUT, name + ".png"))
        done.append((name, im))
        print("wrote", name)
    sheet(done).save(os.path.join(OUT, "_sheet.png"))


if __name__ == "__main__":
    main()
