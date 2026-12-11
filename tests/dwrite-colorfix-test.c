/*
 * Checks src/dwrite-colorfix.c in a LINE prefix where install_emoji has run.
 * It walks the color layers of U+1F380 in Twemoji Mozilla the way LINE's Qt
 * does (read, then step) and the documented way (step, then read).
 * Exit 0: both see the same layers and the glyph has non-empty bounds.
 *
 *   x86_64-w64-mingw32-gcc -O2 -o /tmp/dwrite-colorfix-test.exe tests/dwrite-colorfix-test.c
 *   WINEPREFIX=<prefix> WINEDLLOVERRIDES=dwrite=n,b wine /tmp/dwrite-colorfix-test.exe   # exit 0
 *   WINEPREFIX=<prefix> WINEDLLOVERRIDES=dwrite=b wine /tmp/dwrite-colorfix-test.exe     # exit 1, Wine alone
 */
#include <windows.h>
#include <stdio.h>

typedef struct com_obj { void **vtbl; } com_obj;
typedef struct {
    com_obj *face; FLOAT size; UINT32 count; const UINT16 *indices;
    const FLOAT *advances; const void *offsets; BOOL sideways; UINT32 bidi;
} glyph_run;

#define CALL(obj, slot, type, ...) (((type)(obj)->vtbl[slot])((obj), __VA_ARGS__))

enum { F_FILE_REF = 7, F_FACE = 9, F_ANALYSIS = 23, F2_TRANSLATE = 28,
       FACE_INDICES = 11, E_MOVE_NEXT = 3, E_GET_RUN = 4, A_BOUNDS = 3 };

typedef HRESULT (WINAPI *create_fn)(int, REFIID, void **);
typedef HRESULT (WINAPI *qi_fn)(com_obj *, REFIID, void **);
typedef HRESULT (WINAPI *file_ref_fn)(com_obj *, const WCHAR *, const FILETIME *, com_obj **);
typedef HRESULT (WINAPI *face_fn)(com_obj *, int, UINT32, com_obj *const *, UINT32, int, com_obj **);
typedef HRESULT (WINAPI *indices_fn)(com_obj *, const UINT32 *, UINT32, UINT16 *);
typedef HRESULT (WINAPI *translate_fn)(com_obj *, FLOAT, FLOAT, const glyph_run *, const void *,
                                       int, const void *, UINT32, com_obj **);
typedef HRESULT (WINAPI *get_run_fn)(com_obj *, const void **);
typedef HRESULT (WINAPI *move_next_fn)(com_obj *, BOOL *);
typedef HRESULT (WINAPI *analysis_fn)(com_obj *, const glyph_run *, FLOAT, const void *,
                                      int, int, FLOAT, FLOAT, com_obj **);
typedef HRESULT (WINAPI *bounds_fn)(com_obj *, int, RECT *);

static const GUID iid_factory = {0xb859ee5a, 0xd838, 0x4b5b, {0xa2,0xe8,0x1a,0xdc,0x7d,0x93,0xdb,0x48}};
static const GUID iid_factory2 = {0x0439fc60, 0xca44, 0x4994, {0x8d,0xee,0x3a,0x9a,0xf7,0xb7,0x32,0xec}};

/* Same loop shape as QWindowsFontEngineDirectWrite::imageForGlyph. */
static int count_qt_order(com_obj *e, HRESULT *first)
{
    const void *run;
    BOOL ok = TRUE;
    HRESULT hr = S_OK;
    int n = 0;

    *first = E_FAIL;
    while (SUCCEEDED(hr) && ok) {
        hr = CALL(e, E_GET_RUN, get_run_fn, &run);
        if (n == 0)
            *first = hr;
        if (FAILED(hr))
            break;
        n++;
        hr = CALL(e, E_MOVE_NEXT, move_next_fn, &ok);
    }
    return n;
}

static int count_documented_order(com_obj *e)
{
    const void *run;
    BOOL has = FALSE;
    int n = 0;

    while (SUCCEEDED(CALL(e, E_MOVE_NEXT, move_next_fn, &has)) && has) {
        if (FAILED(CALL(e, E_GET_RUN, get_run_fn, &run)))
            break;
        n++;
    }
    return n;
}

static com_obj *open_face(com_obj *factory, const WCHAR *path)
{
    com_obj *file = NULL, *face = NULL;

    if (FAILED(CALL(factory, F_FILE_REF, file_ref_fn, path, NULL, &file)))
        return NULL;
    if (FAILED(CALL(factory, F_FACE, face_fn, 1, 1, &file, 0, 0, &face)))
        return NULL;
    return face;
}

static com_obj *translate(com_obj *f2, const glyph_run *run)
{
    com_obj *e = NULL;

    if (FAILED(CALL(f2, F2_TRANSLATE, translate_fn, 0.0f, 0.0f, run, NULL, 0, NULL, 0, &e)))
        return NULL;
    return e;
}

int main(void)
{
    HMODULE mod = LoadLibraryW(L"dwrite.dll");
    create_fn create = mod ? (create_fn)(void *)GetProcAddress(mod, "DWriteCreateFactory") : NULL;
    com_obj *factory = NULL, *f2 = NULL, *face, *e1, *e2, *analysis = NULL;
    UINT32 cp = 0x1F380;
    UINT16 glyph = 0;
    FLOAT advance = 0.0f;
    glyph_run run;
    RECT r = {0, 0, 0, 0};
    HRESULT first;
    WCHAR where[MAX_PATH] = L"?";
    int qt, doc;

    if (!create || FAILED(create(0, &iid_factory, (void **)&factory))
        || FAILED(((qi_fn)factory->vtbl[0])(factory, &iid_factory2, (void **)&f2))) {
        puts("FAIL: no DirectWrite factory");
        return 2;
    }
    GetModuleFileNameW(mod, where, MAX_PATH);
    if (!(face = open_face(factory, L"C:\\windows\\Fonts\\Twemoji.Mozilla.ttf"))
        || FAILED(CALL(face, FACE_INDICES, indices_fn, &cp, 1, &glyph)) || !glyph) {
        puts("FAIL: Twemoji face or glyph missing");
        return 2;
    }
    run = (glyph_run){face, 32.0f, 1, &glyph, &advance, NULL, FALSE, 0};
    if (!(e1 = translate(f2, &run)) || !(e2 = translate(f2, &run))) {
        puts("FAIL: TranslateColorGlyphRun");
        return 2;
    }
    qt = count_qt_order(e1, &first);
    doc = count_documented_order(e2);
    if (SUCCEEDED(CALL(factory, F_ANALYSIS, analysis_fn, &run, 1.0f, NULL, 5, 0, 0.0f, 0.0f, &analysis)))
        CALL(analysis, A_BOUNDS, bounds_fn, 1, &r);
    printf("dwrite=%ls glyph=%u qt_order_layers=%d documented_layers=%d first_get_hr=%#lx bounds=%ld,%ld,%ld,%ld\n",
           where, glyph, qt, doc, (unsigned long)first, r.left, r.top, r.right, r.bottom);
    return (qt > 0 && qt == doc && r.right > r.left) ? 0 : 1;
}
