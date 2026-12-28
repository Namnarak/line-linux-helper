/*
 * dwrite.dll shim for LINE on Wine, installed by lib/emoji.sh.
 *
 * Qt calls IDWriteColorGlyphRunEnumerator::GetCurrentRun before its first
 * MoveNext (qwindowsfontenginedirectwrite.cpp, imageForGlyph). Windows answers
 * with the first color layer. Wine answers E_NOT_VALID_STATE (dlls/dwrite/font.c,
 * colorglyphenum_get_current_run), so Qt draws every color emoji as blank space.
 *
 * The shim forwards DWriteCreateFactory to Wine's dwrite, renamed dwrite_real.dll,
 * and patches two vtable slots: the factory's TranslateColorGlyphRun, to reach the
 * enumerator vtable, and the enumerator's GetCurrentRun, which takes the first
 * MoveNext itself when the enumerator has not started yet.
 *
 * The DLL also carries image-mapping.c, which LINE needs to accept its photo viewer,
 * and zone-identifier.c, which keeps ":Zone.Identifier" files out of the download folder.
 */
#include <windows.h>

void install_image_mapping(void); /* image-mapping.c */
void install_zone_identifier(void); /* zone-identifier.c */

__attribute__((used)) static const char shim_marker[] = "line-linux-helper-dwrite-colorfix";

#define DW_E_NOT_VALID_STATE ((HRESULT)0x8007139FL)

/* Slots counted from Wine's dwritefactoryvtbl (main.c) and colorglyphenumvtbl (font.c). */
enum { SLOT_QI = 0, SLOT_RELEASE = 2, SLOT_MOVE_NEXT = 3, SLOT_GET_RUN = 4,
       SLOT_GET_RUN1 = 5, SLOT_TRANSLATE = 28 };

typedef struct com_obj { void **vtbl; } com_obj;
typedef HRESULT (WINAPI *qi_fn)(com_obj *, REFIID, void **);
typedef ULONG (WINAPI *release_fn)(com_obj *);
typedef HRESULT (WINAPI *create_fn)(int, REFIID, void **);
typedef HRESULT (WINAPI *translate_fn)(com_obj *, FLOAT, FLOAT, const void *, const void *,
                                       int, const void *, UINT32, com_obj **);
typedef HRESULT (WINAPI *get_run_fn)(com_obj *, const void **);
typedef HRESULT (WINAPI *move_next_fn)(com_obj *, BOOL *);

static const GUID iid_factory2 = {0x0439fc60, 0xca44, 0x4994, {0x8d,0xee,0x3a,0x9a,0xf7,0xb7,0x32,0xec}};          /* IDWriteFactory2 */
static const GUID iid_enum1 = {0x7c5f86da, 0xc7a1, 0x4f05, {0xb8,0xe1,0x55,0xa1,0x79,0xfe,0x5a,0x35}};             /* IDWriteColorGlyphRunEnumerator1 */

static SRWLOCK patch_lock = SRWLOCK_INIT;
static INIT_ONCE load_once = INIT_ONCE_STATIC_INIT;
static create_fn real_create;
static void *volatile real_translate;
static void *volatile real_get_run;
static void *volatile real_get_run1;

static com_obj *query(com_obj *obj, const GUID *iid)
{
    void *out = NULL;
    if (FAILED(((qi_fn)obj->vtbl[SLOT_QI])(obj, iid, &out)))
        return NULL;
    return out;
}

static void release(com_obj *obj)
{
    ((release_fn)obj->vtbl[SLOT_RELEASE])(obj);
}

/* Point vtbl[slot] at hook. Every vtable patched for one slot must share one original. */
static void patch_slot(void **vtbl, int slot, void *hook, void *volatile *orig)
{
    DWORD old;

    AcquireSRWLockExclusive(&patch_lock);
    if (vtbl[slot] != hook && (!*orig || *orig == vtbl[slot])
        && VirtualProtect(&vtbl[slot], sizeof(void *), PAGE_EXECUTE_READWRITE, &old))
    {
        *orig = vtbl[slot];
        MemoryBarrier();
        vtbl[slot] = hook;
        VirtualProtect(&vtbl[slot], sizeof(void *), old, &old);
    }
    ReleaseSRWLockExclusive(&patch_lock);
}

static HRESULT get_run_started(void *volatile *orig, com_obj *e, const void **run)
{
    get_run_fn get = (get_run_fn)*orig;
    BOOL has = FALSE;
    HRESULT hr = get(e, run);

    if (hr != DW_E_NOT_VALID_STATE)
        return hr;
    if (FAILED(((move_next_fn)e->vtbl[SLOT_MOVE_NEXT])(e, &has)) || !has)
        return hr;
    return get(e, run);
}

static HRESULT WINAPI hook_get_run(com_obj *e, const void **run)
{
    return get_run_started(&real_get_run, e, run);
}

static HRESULT WINAPI hook_get_run1(com_obj *e, const void **run)
{
    return get_run_started(&real_get_run1, e, run);
}

static void patch_enumerator(com_obj *e)
{
    com_obj *e1;

    if (e->vtbl[SLOT_GET_RUN] == (void *)hook_get_run)
        return;
    patch_slot(e->vtbl, SLOT_GET_RUN, (void *)hook_get_run, &real_get_run);
    if (!(e1 = query(e, &iid_enum1)))
        return;
    patch_slot(e1->vtbl, SLOT_GET_RUN1, (void *)hook_get_run1, &real_get_run1);
    release(e1);
}

static HRESULT WINAPI hook_translate(com_obj *f, FLOAT x, FLOAT y, const void *run,
                                     const void *desc, int mode, const void *m,
                                     UINT32 palette, com_obj **out)
{
    HRESULT hr = ((translate_fn)real_translate)(f, x, y, run, desc, mode, m, palette, out);

    if (SUCCEEDED(hr) && out && *out)
        patch_enumerator(*out);
    return hr;
}

static void patch_factory(com_obj *f)
{
    com_obj *f2 = query(f, &iid_factory2);

    if (!f2)
        return;
    patch_slot(f2->vtbl, SLOT_TRANSLATE, (void *)hook_translate, &real_translate);
    release(f2);
}

static BOOL CALLBACK load_real(INIT_ONCE *once, void *param, void **ctx)
{
    HMODULE mod = LoadLibraryW(L"dwrite_real.dll");

    (void)once; (void)param; (void)ctx;
    if (mod)
        real_create = (create_fn)(void *)GetProcAddress(mod, "DWriteCreateFactory");
    return TRUE;
}

__declspec(dllexport) HRESULT WINAPI DWriteCreateFactory(int type, REFIID riid, void **out)
{
    HRESULT hr;

    InitOnceExecuteOnce(&load_once, load_real, NULL, NULL);
    if (!real_create)
        return E_FAIL;
    hr = real_create(type, riid, out);
    if (SUCCEEDED(hr) && out && *out)
        patch_factory((com_obj *)*out);
    return hr;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, void *reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH) {
        DisableThreadLibraryCalls(inst);
        install_image_mapping();
        install_zone_identifier();
    }
    return TRUE;
}
