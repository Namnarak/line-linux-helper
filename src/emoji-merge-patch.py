"""Add newer emoji outlines from Noto Emoji to a COLRv0 Twemoji font.

Twemoji Mozilla 0.7.0 covers emoji through Unicode 14; newer characters such as
U+1FA77 (pink heart) have no glyph there. Noto Emoji is monochrome but covers
newer Unicode releases. Copy its missing glyph outlines into the Twemoji font
so LINE renders every emoji (old ones in color from COLRv0, new ones as
monochrome outlines).

Usage: emoji-merge-patch.py TWEMOJI.ttf NOTO_EMOJI.ttf OUTPUT.ttf
"""
import copy
import sys

from fontTools.ttLib import TTFont
from fontTools.ttLib.scaleUpem import scale_upem
from fontTools.varLib.instancer import instantiateVariableFont


def main(twemoji_path, noto_path, output_path):
    base = TTFont(twemoji_path)
    extra = TTFont(noto_path)
    if "fvar" in extra:
        extra = instantiateVariableFont(extra, {"wght": 400})
    scale_upem(extra, base["head"].unitsPerEm)

    base_cmap = base.getBestCmap()
    extra_cmap = extra.getBestCmap()
    missing = sorted(cp for cp in extra_cmap if cp not in base_cmap)
    if not missing:
        base.save(output_path)
        print("merged 0 missing emoji glyphs")
        return

    glyf, hmtx = base["glyf"], base["hmtx"]
    extra_glyf, extra_hmtx = extra["glyf"], extra["hmtx"]
    copied = {}

    def copy_glyph(name):
        if name in copied:
            return copied[name]
        new_name = "ne_" + name
        copied[name] = new_name
        glyph = copy.deepcopy(extra_glyf[name])
        if glyph.isComposite():
            for component in glyph.components:
                component.glyphName = copy_glyph(component.glyphName)
        glyf[new_name] = glyph
        hmtx[new_name] = extra_hmtx[name]
        return new_name

    for cp in missing:
        new_name = copy_glyph(extra_cmap[cp])
        for table in base["cmap"].tables:
            if table.isUnicode() and table.format in (4, 12):
                if table.format == 12 or cp <= 0x10000:
                    table.cmap[cp] = new_name

    order = list(glyf.glyphs.keys())
    base.setGlyphOrder(order)
    glyf.glyphOrder = order
    base["maxp"].numGlyphs = len(order)
    base.save(output_path)

    saved = TTFont(output_path)
    saved_cmap = saved.getBestCmap()
    lost = [cp for cp in missing if cp not in saved_cmap]
    if lost:
        sys.exit(f"{output_path}: {len(lost)} emoji code points missing after merge")
    print(f"merged {len(missing)} newer emoji glyphs")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2], sys.argv[3])
