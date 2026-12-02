"""Slice Gemini icon sheets (docs/art/icon-prompts.md) into game icons.

    python scripts/icons/slice_sheets.py            # every sheet listed in SHEETS that exists
    python scripts/icons/slice_sheets.py A C        # only these sheets

Each sheet is a 3x3 grid on flat magenta (#FF00FF) in assets/icons/_gen/sheet_<L>.(jpg|png).
Per cell: the background is flood-filled from the cell border through magenta-ish pixels (so pink
inside an icon, walled in by its navy outline, survives), trimmed, and fitted onto a 256 x 256
transparent canvas -> assets/icons/_own/<Name>.png (own art, committed). A preview of every sheet
on the game's navy goes to assets/icons/_gen/preview_<L>.png.
"""

import os
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
GEN = os.path.join(ROOT, "assets", "icons", "_gen")
OUT = os.path.join(ROOT, "assets", "icons", "_own")
SIZE = 256
PAD = 10
INK = (27, 31, 59)

# Icons whose own colour is close to the magenta key: never cut enclosed "holes" out of them.
PINK_ICONS = {"IconGem"}

# Row order: left to right, top row first (docs/art/icon-prompts.md).
SHEETS = {
    "A": ["IconGold", "IconGem", "IconPower", "IconHeart", "OrbSwirl", "OrbPrism", "OrbBloom", "OrbStar", "RiftShard"],
    "B": ["IconSword", "IconHelmet", "IconArmor", "IconGloves", "IconBoots", "IconAmulet", "IconLock", "IconUnlock", "IconEquipBest"],
    "C": ["IconBag", "IconMap", "IconHero", "IconForge", "IconStash", "IconBoard", "IconShop", "IconSettings", "IconParty"],
    "D": ["IconDaily", "IconGift", "IconCheck", "IconArrowLeft", "IconArrowRight", "IconFlag", "IconPortal", "IconChat", "IconSpark"],
    "E": ["IconCrown", "IconTrophy", "IconMedal2", "IconMedal3", "IconFounder", "IconLantern", "IconCrack", "IconSparkle", "IconHand"],
    "F": ["SkillHammer", "SkillLeap", "SkillAnvil", "SkillStorm", "SkillBow", "SkillRain", "SkillHop", "SkillStars", "SkillDodge"],
    "G": ["SkillWrench", "SkillTurret", "SkillMine", "SkillGizmo", "TwistBigOnes", "TwistZoomies", "TwistPopcorn", "IconFlow", "IconSwap"],
    "H": ["CatBack", "CatBadge", "CatEmote", "CatFollower", "CatFrame", "CatNameplate", "CatOutfit", "CatSpotlight", "CatTitle"],
    "I": ["ChatBoss", "ChatGo", "ChatHelp", "ChatNice", "ChatThanks", "ChatWait", "IconMarket", "IconCraft", "IconMastery"],
    "J": ["RuneFire", "RuneFrost", "RuneStorm", "RuneSplit", "RuneChain", "RuneEcho", "RuneBurst", "RuneEmpty", "IconRelic"],
    "K": ["StatusBurn", "StatusChill", "StatusShock", "ComboShatter", "ComboOverload", "ComboFreeze", "IconTier", "IconTorment", "IconRift"],
}


def enclosed_holes(cand: np.ndarray, strict: np.ndarray, filled: np.ndarray) -> np.ndarray:
    """Magenta pockets walled in by an icon (lock shackle, cog hole): a magenta-ish region not
    touching the border that is mostly pure background magenta. Pink art (a gem, a glowing crack
    inside a violet shard) is mostly NOT pure magenta, so it stays."""
    from collections import deque

    h, w = cand.shape
    seen = filled.copy()
    holes = np.zeros_like(cand)
    for y0, x0 in zip(*np.nonzero(cand & ~seen)):
        if seen[y0, x0]:
            continue
        region = []
        q = deque([(y0, x0)])
        seen[y0, x0] = True
        while q:
            y, x = q.popleft()
            region.append((y, x))
            for ny, nx in ((y + 1, x), (y - 1, x), (y, x + 1), (y, x - 1)):
                if 0 <= ny < h and 0 <= nx < w and cand[ny, nx] and not seen[ny, nx]:
                    seen[ny, nx] = True
                    q.append((ny, nx))
        pure = sum(1 for y, x in region if strict[y, x])
        if len(region) >= 8 and pure >= 0.4 * len(region):
            ys, xs = zip(*region)
            holes[list(ys), list(xs)] = True
    return holes


def background_mask(rgb: np.ndarray, holes: bool = True) -> np.ndarray:
    """True where the pixel is magenta background or magenta glow connected to the cell border."""
    r, g, b = (rgb[..., i].astype(np.int32) for i in range(3))
    # magenta-ish: red and blue both well above green (covers JPEG noise, glow halos, AA edges)
    cand = (r - g > 55) & (b - g > 55) & (np.abs(r - b) < 110)
    strict = (r > 165) & (b > 165) & (g < 95)
    filled = np.zeros_like(cand)
    filled[0, :] = cand[0, :]
    filled[-1, :] = cand[-1, :]
    filled[:, 0] = cand[:, 0]
    filled[:, -1] = cand[:, -1]
    while True:
        grown = filled.copy()
        grown[1:, :] |= filled[:-1, :]
        grown[:-1, :] |= filled[1:, :]
        grown[:, 1:] |= filled[:, :-1]
        grown[:, :-1] |= filled[:, 1:]
        grown &= cand
        if (grown == filled).all():
            return (filled | enclosed_holes(cand, strict, filled)) if holes else filled
        filled = grown


def cut(cell: Image.Image, holes: bool = True) -> Image.Image:
    rgb = np.asarray(cell.convert("RGB"))
    bg = background_mask(rgb, holes)
    alpha = np.where(bg, 0, 255).astype(np.uint8)
    rgba = np.dstack([rgb, alpha])
    rgba[bg, :3] = INK  # transparent pixels carry the outline colour, so scaling never fringes pink
    img = Image.fromarray(rgba, "RGBA")
    box = img.getchannel("A").getbbox()
    if box is None:
        raise ValueError("empty cell")
    img = img.crop(box)
    w, h = img.size
    scale = (SIZE - 2 * PAD) / max(w, h)
    img = img.resize((max(1, round(w * scale)), max(1, round(h * scale))), Image.LANCZOS)
    canvas = Image.new("RGBA", (SIZE, SIZE), INK + (0,))
    canvas.alpha_composite(img, ((SIZE - img.width) // 2, (SIZE - img.height) // 2))
    return canvas


def sheet_path(letter: str):
    for ext in ("png", "jpg", "jpeg", "webp"):
        p = os.path.join(GEN, f"sheet_{letter}.{ext}")
        if os.path.exists(p):
            return p
    return None


def main(letters):
    os.makedirs(OUT, exist_ok=True)
    for letter in letters:
        path = sheet_path(letter)
        if path is None:
            continue
        sheet = Image.open(path).convert("RGB")
        W, H = sheet.size
        preview = Image.new("RGBA", (3 * SIZE, 3 * SIZE), (30, 36, 72, 255))
        for i, name in enumerate(SHEETS[letter]):
            cx, cy = i % 3, i // 3
            cell = sheet.crop((cx * W // 3, cy * H // 3, (cx + 1) * W // 3, (cy + 1) * H // 3))
            icon = cut(cell, name not in PINK_ICONS)
            icon.save(os.path.join(OUT, f"{name}.png"))
            preview.alpha_composite(icon, (cx * SIZE, cy * SIZE))
        preview.save(os.path.join(GEN, f"preview_{letter}.png"))
        print(f"sheet {letter}: {len(SHEETS[letter])} icons -> {OUT}")


if __name__ == "__main__":
    main(sys.argv[1:] or list(SHEETS))
