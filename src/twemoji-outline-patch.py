"""Give every COLRv0 base glyph in a font an outline built from its own layers.

LINE's Qt measures a base glyph before it looks at color layers and drops empty
ones, and Twemoji Mozilla's base glyphs are empty. A composite of the layer
glyphs gives each one correct bounds.

Usage: twemoji-outline-patch.py SOURCE.ttf OUTPUT.ttf
"""
import sys

from fontTools.ttLib import TTFont
from fontTools.ttLib.tables._g_l_y_f import Glyph, GlyphComponent

ROUND_XY_TO_GRID = 0x4


def outline_from_layers(glyf, layers):
    components = []
    for layer in layers:
        if glyf[layer.name].numberOfContours == 0:
            continue
        component = GlyphComponent()
        component.glyphName, component.x, component.y = layer.name, 0, 0
        component.flags = ROUND_XY_TO_GRID
        components.append(component)
    if not components:
        return None
    glyph = Glyph()
    glyph.numberOfContours = -1
    glyph.components = components
    glyph.recalcBounds(glyf)
    return glyph


def main(src, dst):
    font = TTFont(src)
    glyf, hmtx = font["glyf"], font["hmtx"]
    patched = []
    for base, layers in font["COLR"].ColorLayers.items():
        if glyf[base].numberOfContours != 0:
            continue
        glyph = outline_from_layers(glyf, layers)
        if glyph is None:
            continue
        glyf[base] = glyph
        # Renderers place a TrueType outline by its left side bearing, so it must
        # equal the new xMin or the outline shifts away from the color layers.
        hmtx[base] = (hmtx[base][0], glyph.xMin)
        patched.append(base)
    if not patched:
        sys.exit(f"{src}: no empty COLRv0 base glyphs to patch")
    font.save(dst)

    saved = TTFont(dst)
    shifted = [n for n in patched if saved["hmtx"][n][1] != saved["glyf"][n].xMin]
    if shifted:
        sys.exit(f"{dst}: {len(shifted)} glyphs have a side bearing that differs from xMin")
    print(f"patched {len(patched)} base glyphs")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2])
