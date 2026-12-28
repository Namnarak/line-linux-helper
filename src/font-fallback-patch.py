"""Build a broad symbol fallback font from DejaVu Sans and Noto script fonts.

Qt asks Windows for "Segoe UI Symbol" for glyphs missing from LINE's UI font.
A single fallback family must cover common symbols plus decorative scripts used
in LINE names (Javanese, Tibetan, and other Noto scripts DejaVu lacks).

Usage: font-fallback-patch.py BASE.ttf OUTPUT.ttf [EXTRA.ttf ...]
"""
import copy
import sys

from fontTools.ttLib import TTFont
from fontTools.ttLib.scaleUpem import scale_upem
from fontTools.varLib.instancer import instantiateVariableFont

FAMILY = "LINE Symbols Fallback"
STYLE = "Regular"
PS_NAME = "LineSymbolsFallback-Regular"


def rename_font(font):
    name = font["name"]
    for record in list(name.names):
        if record.nameID in (1, 4, 6, 16, 17, 18, 21, 22):
            name.removeNames(nameID=record.nameID)
    for platform, enc, lang in ((3, 1, 0x409), (1, 0, 0)):
        name.setName(FAMILY, 1, platform, enc, lang)
        name.setName(FAMILY, 4, platform, enc, lang)
        name.setName(PS_NAME, 6, platform, enc, lang)
        name.setName(STYLE, 2, platform, enc, lang)
        name.setName("Regular", 17, platform, enc, lang)


def main(base_path, output_path, extra_paths):
    base = TTFont(base_path)
    glyf, hmtx = base["glyf"], base["hmtx"]
    base_cmap = base.getBestCmap()
    copied = {}
    merged_codepoints = 0

    def copy_glyph(source_glyf, source_hmtx, name, prefix):
        key = (prefix, name)
        if key in copied:
            return copied[key]
        new_name = f"{prefix}_{name}"
        copied[key] = new_name
        glyph = copy.deepcopy(source_glyf[name])
        if glyph.isComposite():
            for component in glyph.components:
                component.glyphName = copy_glyph(source_glyf, source_hmtx, component.glyphName, prefix)
        glyf[new_name] = glyph
        hmtx[new_name] = source_hmtx[name]
        return new_name

    for index, extra_path in enumerate(extra_paths):
        extra = TTFont(extra_path)
        if "fvar" in extra:
            extra = instantiateVariableFont(extra, {"wght": 400})
        scale_upem(extra, base["head"].unitsPerEm)
        extra_cmap = extra.getBestCmap()
        extra_glyf, extra_hmtx = extra["glyf"], extra["hmtx"]
        for cp, glyph_name in sorted(extra_cmap.items()):
            if cp in base_cmap:
                continue
            if 0xE000 <= cp <= 0xF8FF:
                continue
            new_name = copy_glyph(extra_glyf, extra_hmtx, glyph_name, f"fb{index}")
            for table in base["cmap"].tables:
                if table.isUnicode() and table.format in (4, 12):
                    if table.format == 12 or cp <= 0x10000:
                        table.cmap[cp] = new_name
            base_cmap[cp] = new_name
            merged_codepoints += 1

    order = list(glyf.glyphs.keys())
    base.setGlyphOrder(order)
    glyf.glyphOrder = order
    base["maxp"].numGlyphs = len(order)
    rename_font(base)
    base.save(output_path)

    saved = TTFont(output_path)
    print(f"built {FAMILY}: {len(saved.getGlyphOrder())} glyphs, {merged_codepoints} fallback code points")


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2], sys.argv[3:])
