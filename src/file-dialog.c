/*
 * Ported from Premkub06/line-desktop-nix (MIT License).
 *
 * COM InprocServer32 File Dialog DLL (line_filedlg.dll).
 *
 * Implements CLSID_FileOpenDialog and CLSID_FileSaveDialog by invoking the host
 * helper at $LINE_FILE_DIALOG_BIN via start.exe /unix and returning IShellItem /
 * IShellItemArray results.
 */
#define COBJMACROS
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <objbase.h>
#include <shobjidl.h>
#include <shlobj.h>
#include <wchar.h>
#include <stdlib.h>
#include <string.h>

#if defined(__clang__)
#pragma clang diagnostic ignored "-Wdll-attribute-on-redeclaration"
#endif

__attribute__((used)) static const char helper_marker[] = "line-linux-helper-filedlg-shim";

static volatile LONG g_lock_count = 0;

/* --------------------------------------------------------------------------
 * Minimal fallback IShellItem for non-existent Save As paths where Wine's
 * SHCreateItemFromParsingName returns HRESULT_FROM_WIN32(ERROR_FILE_NOT_FOUND).
 * -------------------------------------------------------------------------- */
typedef struct {
    IShellItem iface;
    LONG ref;
    WCHAR *path;
} SimpleShellItem;

static inline SimpleShellItem *impl_from_IShellItem(IShellItem *iface)
{
    return (SimpleShellItem *)iface;
}

static HRESULT WINAPI simple_item_QueryInterface(IShellItem *iface, REFIID riid, void **ppv)
{
    if (!ppv)
        return E_POINTER;
    if (IsEqualIID(riid, &IID_IUnknown) || IsEqualIID(riid, &IID_IShellItem)) {
        *ppv = iface;
        IShellItem_AddRef(iface);
        return S_OK;
    }
    *ppv = NULL;
    return E_NOINTERFACE;
}

static ULONG WINAPI simple_item_AddRef(IShellItem *iface)
{
    SimpleShellItem *self = impl_from_IShellItem(iface);
    return (ULONG)InterlockedIncrement(&self->ref);
}

static ULONG WINAPI simple_item_Release(IShellItem *iface)
{
    SimpleShellItem *self = impl_from_IShellItem(iface);
    ULONG ref = (ULONG)InterlockedDecrement(&self->ref);
    if (ref == 0) {
        free(self->path);
        free(self);
        InterlockedDecrement(&g_lock_count);
    }
    return ref;
}

static HRESULT WINAPI simple_item_BindToHandler(IShellItem *iface, IBindCtx *pbc,
                                                REFGUID bhid, REFIID riid, void **ppv)
{
    (void)iface; (void)pbc; (void)bhid; (void)riid;
    if (ppv) *ppv = NULL;
    return E_NOTIMPL;
}

static HRESULT WINAPI simple_item_GetParent(IShellItem *iface, IShellItem **ppsi)
{
    SimpleShellItem *self = impl_from_IShellItem(iface);
    if (!ppsi)
        return E_POINTER;
    *ppsi = NULL;
    const WCHAR *slash = wcsrchr(self->path, L'\\');
    if (!slash || slash == self->path)
        return E_FAIL;
    size_t len = (size_t)(slash - self->path);
    WCHAR *dir = (WCHAR *)malloc((len + 2) * sizeof(WCHAR));
    if (!dir)
        return E_OUTOFMEMORY;
    memcpy(dir, self->path, len * sizeof(WCHAR));
    if (len == 2 && dir[1] == L':')
        dir[len++] = L'\\';
    dir[len] = L'\0';
    HRESULT hr = SHCreateItemFromParsingName(dir, NULL, &IID_IShellItem, (void **)ppsi);
    free(dir);
    return hr;
}

static HRESULT WINAPI simple_item_GetDisplayName(IShellItem *iface, SIGDN sigdnName, LPWSTR *ppszName)
{
    SimpleShellItem *self = impl_from_IShellItem(iface);
    if (!ppszName)
        return E_POINTER;
    *ppszName = NULL;

    const WCHAR *src = self->path;
    if (sigdnName == SIGDN_NORMALDISPLAY || sigdnName == SIGDN_PARENTRELATIVEPARSING) {
        const WCHAR *slash = wcsrchr(self->path, L'\\');
        if (slash && slash[1])
            src = slash + 1;
    }

    size_t bytes = (wcslen(src) + 1) * sizeof(WCHAR);
    WCHAR *out = (WCHAR *)CoTaskMemAlloc(bytes);
    if (!out)
        return E_OUTOFMEMORY;
    memcpy(out, src, bytes);
    *ppszName = out;
    return S_OK;
}

static HRESULT WINAPI simple_item_GetAttributes(IShellItem *iface, SFGAOF sfgaoMask, SFGAOF *psfgaoAttribs)
{
    (void)iface;
    if (!psfgaoAttribs)
        return E_POINTER;
    *psfgaoAttribs = SFGAO_FILESYSTEM & sfgaoMask;
    return S_OK;
}

static HRESULT WINAPI simple_item_Compare(IShellItem *iface, IShellItem *psi, SICHINTF hint, int *piOrder)
{
    (void)iface; (void)psi; (void)hint;
    if (piOrder) *piOrder = 1;
    return S_FALSE;
}

static IShellItemVtbl g_simple_item_vtbl = {
    simple_item_QueryInterface,
    simple_item_AddRef,
    simple_item_Release,
    simple_item_BindToHandler,
    simple_item_GetParent,
    simple_item_GetDisplayName,
    simple_item_GetAttributes,
    simple_item_Compare,
};

static HRESULT create_shell_item_for_path(const WCHAR *path, IShellItem **out)
{
    if (!out)
        return E_POINTER;
    *out = NULL;
    if (!path || !*path)
        return E_INVALIDARG;

    HRESULT hr = SHCreateItemFromParsingName(path, NULL, &IID_IShellItem, (void **)out);
    if (SUCCEEDED(hr) && *out)
        return S_OK;

    SimpleShellItem *item = (SimpleShellItem *)calloc(1, sizeof(SimpleShellItem));
    if (!item)
        return E_OUTOFMEMORY;
    item->iface.lpVtbl = &g_simple_item_vtbl;
    item->ref = 1;
    item->path = _wcsdup(path);
    if (!item->path) {
        free(item);
        return E_OUTOFMEMORY;
    }
    InterlockedIncrement(&g_lock_count);
    *out = &item->iface;
    return S_OK;
}

/* --------------------------------------------------------------------------
 * Minimal IShellItemArray holding our selected IShellItem* results.
 * -------------------------------------------------------------------------- */
typedef struct {
    IShellItemArray iface;
    LONG ref;
    IShellItem **items;
    DWORD count;
} SimpleItemArray;

static inline SimpleItemArray *impl_from_IShellItemArray(IShellItemArray *iface)
{
    return (SimpleItemArray *)iface;
}

static HRESULT WINAPI item_array_QueryInterface(IShellItemArray *iface, REFIID riid, void **ppv)
{
    if (!ppv)
        return E_POINTER;
    if (IsEqualIID(riid, &IID_IUnknown) || IsEqualIID(riid, &IID_IShellItemArray)) {
        *ppv = iface;
        IShellItemArray_AddRef(iface);
        return S_OK;
    }
    *ppv = NULL;
    return E_NOINTERFACE;
}

static ULONG WINAPI item_array_AddRef(IShellItemArray *iface)
{
    SimpleItemArray *self = impl_from_IShellItemArray(iface);
    return (ULONG)InterlockedIncrement(&self->ref);
}

static ULONG WINAPI item_array_Release(IShellItemArray *iface)
{
    SimpleItemArray *self = impl_from_IShellItemArray(iface);
    ULONG ref = (ULONG)InterlockedDecrement(&self->ref);
    if (ref == 0) {
        for (DWORD i = 0; i < self->count; i++) {
            if (self->items[i])
                IShellItem_Release(self->items[i]);
        }
        free(self->items);
        free(self);
        InterlockedDecrement(&g_lock_count);
    }
    return ref;
}

static HRESULT WINAPI item_array_BindToHandler(IShellItemArray *iface, IBindCtx *pbc,
                                               REFGUID bhid, REFIID riid, void **ppv)
{
    (void)iface; (void)pbc; (void)bhid; (void)riid;
    if (ppv) *ppv = NULL;
    return E_NOTIMPL;
}

static HRESULT WINAPI item_array_GetPropertyStore(IShellItemArray *iface, GETPROPERTYSTOREFLAGS flags,
                                                  REFIID riid, void **ppv)
{
    (void)iface; (void)flags; (void)riid;
    if (ppv) *ppv = NULL;
    return E_NOTIMPL;
}

static HRESULT WINAPI item_array_GetPropertyDescriptionList(IShellItemArray *iface, REFPROPERTYKEY keyType,
                                                            REFIID riid, void **ppv)
{
    (void)iface; (void)keyType; (void)riid;
    if (ppv) *ppv = NULL;
    return E_NOTIMPL;
}

static HRESULT WINAPI item_array_GetAttributes(IShellItemArray *iface, SIATTRIBFLAGS AttribFlags,
                                               SFGAOF sfgaoMask, SFGAOF *psfgaoAttribs)
{
    (void)iface; (void)AttribFlags;
    if (psfgaoAttribs)
        *psfgaoAttribs = SFGAO_FILESYSTEM & sfgaoMask;
    return S_OK;
}

static HRESULT WINAPI item_array_GetCount(IShellItemArray *iface, DWORD *pdwNumItems)
{
    SimpleItemArray *self = impl_from_IShellItemArray(iface);
    if (!pdwNumItems)
        return E_POINTER;
    *pdwNumItems = self->count;
    return S_OK;
}

static HRESULT WINAPI item_array_GetItemAt(IShellItemArray *iface, DWORD dwIndex, IShellItem **ppsi)
{
    SimpleItemArray *self = impl_from_IShellItemArray(iface);
    if (!ppsi)
        return E_POINTER;
    *ppsi = NULL;
    if (dwIndex >= self->count)
        return E_INVALIDARG;
    *ppsi = self->items[dwIndex];
    IShellItem_AddRef(*ppsi);
    return S_OK;
}

static HRESULT WINAPI item_array_EnumItems(IShellItemArray *iface, IEnumShellItems **ppenum)
{
    (void)iface;
    if (ppenum) *ppenum = NULL;
    return E_NOTIMPL;
}

static IShellItemArrayVtbl g_item_array_vtbl = {
    item_array_QueryInterface,
    item_array_AddRef,
    item_array_Release,
    item_array_BindToHandler,
    item_array_GetPropertyStore,
    item_array_GetPropertyDescriptionList,
    item_array_GetAttributes,
    item_array_GetCount,
    item_array_GetItemAt,
    item_array_EnumItems,
};

static HRESULT create_item_array(WCHAR **paths, DWORD count, IShellItemArray **out)
{
    if (!out)
        return E_POINTER;
    *out = NULL;
    if (count == 0)
        return E_FAIL;

    SimpleItemArray *arr = (SimpleItemArray *)calloc(1, sizeof(SimpleItemArray));
    if (!arr)
        return E_OUTOFMEMORY;
    arr->iface.lpVtbl = &g_item_array_vtbl;
    arr->ref = 1;
    arr->items = (IShellItem **)calloc(count, sizeof(IShellItem *));
    if (!arr->items) {
        free(arr);
        return E_OUTOFMEMORY;
    }

    for (DWORD i = 0; i < count; i++) {
        HRESULT hr = create_shell_item_for_path(paths[i], &arr->items[arr->count]);
        if (SUCCEEDED(hr) && arr->items[arr->count])
            arr->count++;
    }

    if (arr->count == 0) {
        free(arr->items);
        free(arr);
        return E_FAIL;
    }

    InterlockedIncrement(&g_lock_count);
    *out = &arr->iface;
    return S_OK;
}

/* --------------------------------------------------------------------------
 * Native Linux IFileOpenDialog / IFileSaveDialog implementation
 * -------------------------------------------------------------------------- */
typedef struct {
    IFileOpenDialog open_iface;
    IFileSaveDialog save_iface;
    LONG ref;
    BOOL is_save;
    FILEOPENDIALOGOPTIONS options;
    UINT file_type_index;
    IFileDialogEvents *events;
    DWORD advise_cookie;
    WCHAR *title;
    WCHAR *file_name;
    WCHAR *default_ext;
    WCHAR *folder;
    WCHAR *filters; /* pipe-delimited: "Name|*.jpg;*.png\nName2|*.*" */
    WCHAR **results;
    DWORD result_count;
} NativeFileDialog;

static inline NativeFileDialog *from_open(IFileOpenDialog *iface)
{
    return (NativeFileDialog *)iface;
}

static inline NativeFileDialog *from_save(IFileSaveDialog *iface)
{
    return (NativeFileDialog *)((char *)iface - offsetof(NativeFileDialog, save_iface));
}

static void free_results(NativeFileDialog *self)
{
    for (DWORD i = 0; i < self->result_count; i++)
        free(self->results[i]);
    free(self->results);
    self->results = NULL;
    self->result_count = 0;
}

static void set_wstr(WCHAR **dst, LPCWSTR src)
{
    free(*dst);
    *dst = (src && *src) ? _wcsdup(src) : NULL;
}

static void append_quoted(WCHAR *dst, size_t cap, const WCHAR *arg)
{
    size_t len = wcslen(dst);
    if (len + 3 >= cap)
        return;
    dst[len++] = L' ';
    dst[len++] = L'"';
    while (*arg && len + 2 < cap) {
        size_t bs = 0;
        while (*arg == L'\\') {
            bs++;
            arg++;
        }
        if (*arg == L'\0') {
            /* Double trailing backslashes so they don't escape the closing quote */
            for (size_t i = 0; i < bs * 2 && len + 2 < cap; i++)
                dst[len++] = L'\\';
            break;
        } else if (*arg == L'"') {
            /* Double backslashes before a quote and escape the quote itself */
            for (size_t i = 0; i < bs * 2 + 1 && len + 2 < cap; i++)
                dst[len++] = L'\\';
            if (len + 2 < cap)
                dst[len++] = L'"';
            arg++;
        } else {
            for (size_t i = 0; i < bs && len + 2 < cap; i++)
                dst[len++] = L'\\';
            if (len + 2 < cap)
                dst[len++] = *arg++;
        }
    }
    if (len + 1 < cap)
        dst[len++] = L'"';
    dst[len] = L'\0';
}

static HRESULT read_utf8_lines(const WCHAR *file_path, WCHAR ***out_lines, DWORD *out_count)
{
    *out_lines = NULL;
    *out_count = 0;

    HANDLE h = CreateFileW(file_path, GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                           NULL, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, NULL);
    if (h == INVALID_HANDLE_VALUE)
        return E_FAIL;

    DWORD size = GetFileSize(h, NULL);
    if (size == INVALID_FILE_SIZE || size == 0) {
        CloseHandle(h);
        return S_OK;
    }

    char *buf = (char *)malloc((size_t)size + 1);
    if (!buf) {
        CloseHandle(h);
        return E_OUTOFMEMORY;
    }

    DWORD read_bytes = 0;
    BOOL ok = ReadFile(h, buf, size, &read_bytes, NULL);
    CloseHandle(h);
    if (!ok || read_bytes == 0) {
        free(buf);
        return S_OK;
    }
    buf[read_bytes] = '\0';

    WCHAR **lines = NULL;
    DWORD count = 0;
    char *p = buf;
    while (*p) {
        char *nl = strchr(p, '\n');
        size_t len = nl ? (size_t)(nl - p) : strlen(p);
        while (len > 0 && (p[len - 1] == '\r' || p[len - 1] == '\n'))
            len--;
        if (len > 0) {
            int wlen = MultiByteToWideChar(CP_UTF8, 0, p, (int)len, NULL, 0);
            if (wlen > 0) {
                WCHAR *wstr = (WCHAR *)malloc(((size_t)wlen + 1) * sizeof(WCHAR));
                if (wstr) {
                    MultiByteToWideChar(CP_UTF8, 0, p, (int)len, wstr, wlen);
                    wstr[wlen] = L'\0';
                    WCHAR **next = (WCHAR **)realloc(lines, ((size_t)count + 1) * sizeof(WCHAR *));
                    if (next) {
                        lines = next;
                        lines[count++] = wstr;
                    } else {
                        free(wstr);
                    }
                }
            }
        }
        if (!nl)
            break;
        p = nl + 1;
    }

    free(buf);
    *out_lines = lines;
    *out_count = count;
    return S_OK;
}

static HRESULT dlg_query_interface(NativeFileDialog *self, REFIID riid, void **ppv)
{
    if (!ppv)
        return E_POINTER;

    if (IsEqualIID(riid, &IID_IUnknown) || IsEqualIID(riid, &IID_IModalWindow) || IsEqualIID(riid, &IID_IFileDialog)) {
        *ppv = self->is_save ? (void *)&self->save_iface : (void *)&self->open_iface;
        InterlockedIncrement(&self->ref);
        return S_OK;
    }
    if (!self->is_save && IsEqualIID(riid, &IID_IFileOpenDialog)) {
        *ppv = &self->open_iface;
        InterlockedIncrement(&self->ref);
        return S_OK;
    }
    if (self->is_save && IsEqualIID(riid, &IID_IFileSaveDialog)) {
        *ppv = &self->save_iface;
        InterlockedIncrement(&self->ref);
        return S_OK;
    }
    *ppv = NULL;
    return E_NOINTERFACE;
}

static ULONG dlg_add_ref(NativeFileDialog *self)
{
    return (ULONG)InterlockedIncrement(&self->ref);
}

static ULONG dlg_release(NativeFileDialog *self)
{
    ULONG ref = (ULONG)InterlockedDecrement(&self->ref);
    if (ref == 0) {
        if (self->events) {
            IFileDialogEvents_Release(self->events);
            self->events = NULL;
        }
        free(self->title);
        free(self->file_name);
        free(self->default_ext);
        free(self->folder);
        free(self->filters);
        free_results(self);
        free(self);
        InterlockedDecrement(&g_lock_count);
    }
    return ref;
}

static HRESULT dlg_advise(NativeFileDialog *self, IFileDialogEvents *pfde, DWORD *pdwCookie)
{
    if (!pfde || !pdwCookie)
        return E_POINTER;
    if (self->events)
        IFileDialogEvents_Release(self->events);
    self->events = pfde;
    IFileDialogEvents_AddRef(self->events);
    self->advise_cookie++;
    if (self->advise_cookie == 0)
        self->advise_cookie = 1;
    *pdwCookie = self->advise_cookie;
    return S_OK;
}

static HRESULT dlg_unadvise(NativeFileDialog *self, DWORD dwCookie)
{
    if (self->events && dwCookie == self->advise_cookie) {
        IFileDialogEvents_Release(self->events);
        self->events = NULL;
    }
    return S_OK;
}

static void pump_messages(void)
{
    MSG msg;
    while (PeekMessageW(&msg, NULL, 0, 0, PM_REMOVE)) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
}

static HRESULT dlg_show(NativeFileDialog *self, HWND hwndOwner)
{
    free_results(self);

    WCHAR helper_bin[1024];
    DWORD helper_len = GetEnvironmentVariableW(L"LINE_FILE_DIALOG_BIN", helper_bin, ARRAYSIZE(helper_bin));
    if (helper_len == 0 || helper_len >= ARRAYSIZE(helper_bin))
        return E_FAIL;

    WCHAR temp_dir[MAX_PATH];
    WCHAR out_file[MAX_PATH];
    WCHAR done_file[MAX_PATH + 16];
    WCHAR running_file[MAX_PATH + 16];
    if (!GetTempPathW(ARRAYSIZE(temp_dir), temp_dir))
        return E_FAIL;
    if (!GetTempFileNameW(temp_dir, L"lfd", 0, out_file))
        return E_FAIL;

    swprintf(done_file, ARRAYSIZE(done_file), L"%ls.done", out_file);
    swprintf(running_file, ARRAYSIZE(running_file), L"%ls.running", out_file);
    DeleteFileW(done_file);
    DeleteFileW(running_file);

    const WCHAR *mode = L"open";
    if (self->is_save) {
        mode = L"save";
    } else if (self->options & FOS_PICKFOLDERS) {
        mode = L"folder";
    } else if (self->options & FOS_ALLOWMULTISELECT) {
        mode = L"open-multi";
    }

    WCHAR cmdline[8192];
    wcsncpy(cmdline, L"C:\\windows\\system32\\start.exe /unix", ARRAYSIZE(cmdline) - 1);
    cmdline[ARRAYSIZE(cmdline) - 1] = L'\0';
    append_quoted(cmdline, ARRAYSIZE(cmdline), helper_bin);
    append_quoted(cmdline, ARRAYSIZE(cmdline), mode);
    append_quoted(cmdline, ARRAYSIZE(cmdline), out_file);
    append_quoted(cmdline, ARRAYSIZE(cmdline), self->title ? self->title : L"");
    append_quoted(cmdline, ARRAYSIZE(cmdline), self->folder ? self->folder : L"");
    append_quoted(cmdline, ARRAYSIZE(cmdline), self->file_name ? self->file_name : L"");
    append_quoted(cmdline, ARRAYSIZE(cmdline), self->default_ext ? self->default_ext : L"");
    append_quoted(cmdline, ARRAYSIZE(cmdline), self->filters ? self->filters : L"");

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    si.cb = sizeof(si);
    ZeroMemory(&pi, sizeof(pi));

    if (!CreateProcessW(L"C:\\windows\\system32\\start.exe", cmdline, NULL, NULL, FALSE,
                        CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
        DeleteFileW(out_file);
        return E_FAIL;
    }

    BOOL was_enabled = (hwndOwner && IsWindow(hwndOwner) && IsWindowEnabled(hwndOwner));
    if (was_enabled)
        EnableWindow(hwndOwner, FALSE);

    /*
     * Wine's start.exe /unix spawns the Linux process asynchronously and exits immediately
     * (even with /wait). Instead of relying on pi.hProcess, wait for the helper's atomic
     * .done sentinel file while pumping Win32 paint/timer messages so LINE stays responsive.
     */
    ULONGLONG start_ms = GetTickCount64();
    BOOL helper_started = FALSE;
    for (;;) {
        if (GetFileAttributesW(done_file) != INVALID_FILE_ATTRIBUTES)
            break;
        if (!helper_started && GetFileAttributesW(running_file) != INVALID_FILE_ATTRIBUTES)
            helper_started = TRUE;
        if (!helper_started && (GetTickCount64() - start_ms) > 8000)
            break;

        DWORD wait = MsgWaitForMultipleObjects(0, NULL, FALSE, 25, QS_ALLINPUT);
        if (wait == WAIT_OBJECT_0)
            pump_messages();
    }

    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);

    read_utf8_lines(out_file, &self->results, &self->result_count);
    DeleteFileW(out_file);
    DeleteFileW(done_file);
    DeleteFileW(running_file);

    if (was_enabled && IsWindow(hwndOwner)) {
        EnableWindow(hwndOwner, TRUE);
        SetForegroundWindow(hwndOwner);
    }

    if (self->result_count == 0)
        return HRESULT_FROM_WIN32(ERROR_CANCELLED);

    /* Remember parent folder of the first chosen path for GetFolder() */
    const WCHAR *slash = wcsrchr(self->results[0], L'\\');
    if (slash && slash > self->results[0]) {
        size_t len = (size_t)(slash - self->results[0]);
        WCHAR *dir = (WCHAR *)malloc((len + 2) * sizeof(WCHAR));
        if (dir) {
            memcpy(dir, self->results[0], len * sizeof(WCHAR));
            if (len == 2 && dir[1] == L':')
                dir[len++] = L'\\';
            dir[len] = L'\0';
            set_wstr(&self->folder, dir);
            free(dir);
        }
    }

    /* Notify Qt6's IFileDialogEvents handler (OnSelectionChange + OnFileOk) before Show() returns */
    if (self->events) {
        IFileDialog *fd = self->is_save ? (IFileDialog *)&self->save_iface
                                        : (IFileDialog *)&self->open_iface;
        IFileDialogEvents_OnSelectionChange(self->events, fd);
        HRESULT ok_hr = IFileDialogEvents_OnFileOk(self->events, fd);
        if (ok_hr == S_FALSE) {
            free_results(self);
            return HRESULT_FROM_WIN32(ERROR_CANCELLED);
        }
    }

    return S_OK;
}

static HRESULT dlg_set_file_types(NativeFileDialog *self, UINT cFileTypes, const COMDLG_FILTERSPEC *rgFilterSpec)
{
    free(self->filters);
    self->filters = NULL;
    if (cFileTypes == 0 || !rgFilterSpec)
        return S_OK;

    size_t cap = 4096;
    WCHAR *buf = (WCHAR *)calloc(cap, sizeof(WCHAR));
    if (!buf)
        return E_OUTOFMEMORY;

    size_t pos = 0;
    for (UINT i = 0; i < cFileTypes; i++) {
        const WCHAR *name = rgFilterSpec[i].pszName ? rgFilterSpec[i].pszName : L"Files";
        const WCHAR *spec = rgFilterSpec[i].pszSpec ? rgFilterSpec[i].pszSpec : L"*.*";
        size_t need = wcslen(name) + wcslen(spec) + 4;
        if (pos + need >= cap)
            break;
        if (pos > 0)
            buf[pos++] = L'\n';
        wcscpy(buf + pos, name);
        pos += wcslen(name);
        buf[pos++] = L'|';
        wcscpy(buf + pos, spec);
        pos += wcslen(spec);
    }
    self->filters = buf;
    return S_OK;
}

static HRESULT dlg_set_folder_item(NativeFileDialog *self, IShellItem *psi)
{
    if (!psi)
        return S_OK;
    LPWSTR path = NULL;
    if (SUCCEEDED(IShellItem_GetDisplayName(psi, SIGDN_FILESYSPATH, &path)) && path) {
        set_wstr(&self->folder, path);
        CoTaskMemFree(path);
    }
    return S_OK;
}

static HRESULT dlg_get_folder(NativeFileDialog *self, IShellItem **ppsi)
{
    if (!ppsi)
        return E_POINTER;
    if (!self->folder || !*self->folder) {
        *ppsi = NULL;
        return E_FAIL;
    }
    return create_shell_item_for_path(self->folder, ppsi);
}

static HRESULT dlg_get_result(NativeFileDialog *self, IShellItem **ppsi)
{
    if (!ppsi)
        return E_POINTER;
    *ppsi = NULL;
    if (self->result_count == 0 || !self->results)
        return E_FAIL;
    return create_shell_item_for_path(self->results[0], ppsi);
}

static HRESULT dlg_get_results(NativeFileDialog *self, IShellItemArray **ppenum)
{
    return create_item_array(self->results, self->result_count, ppenum);
}

/* ---- IFileOpenDialog vtable thunks ---- */
static HRESULT WINAPI open_QueryInterface(IFileOpenDialog *i, REFIID r, void **p) { return dlg_query_interface(from_open(i), r, p); }
static ULONG WINAPI open_AddRef(IFileOpenDialog *i) { return dlg_add_ref(from_open(i)); }
static ULONG WINAPI open_Release(IFileOpenDialog *i) { return dlg_release(from_open(i)); }
static HRESULT WINAPI open_Show(IFileOpenDialog *i, HWND h) { return dlg_show(from_open(i), h); }
static HRESULT WINAPI open_SetFileTypes(IFileOpenDialog *i, UINT c, const COMDLG_FILTERSPEC *r) { return dlg_set_file_types(from_open(i), c, r); }
static HRESULT WINAPI open_SetFileTypeIndex(IFileOpenDialog *i, UINT idx) { from_open(i)->file_type_index = idx; return S_OK; }
static HRESULT WINAPI open_GetFileTypeIndex(IFileOpenDialog *i, UINT *idx) { if (!idx) return E_POINTER; *idx = from_open(i)->file_type_index ? from_open(i)->file_type_index : 1; return S_OK; }
static HRESULT WINAPI open_Advise(IFileOpenDialog *i, IFileDialogEvents *e, DWORD *c) { return dlg_advise(from_open(i), e, c); }
static HRESULT WINAPI open_Unadvise(IFileOpenDialog *i, DWORD c) { return dlg_unadvise(from_open(i), c); }
static HRESULT WINAPI open_SetOptions(IFileOpenDialog *i, FILEOPENDIALOGOPTIONS o) { from_open(i)->options = o; return S_OK; }
static HRESULT WINAPI open_GetOptions(IFileOpenDialog *i, FILEOPENDIALOGOPTIONS *o) { if (!o) return E_POINTER; *o = from_open(i)->options; return S_OK; }
static HRESULT WINAPI open_SetDefaultFolder(IFileOpenDialog *i, IShellItem *psi) { return dlg_set_folder_item(from_open(i), psi); }
static HRESULT WINAPI open_SetFolder(IFileOpenDialog *i, IShellItem *psi) { return dlg_set_folder_item(from_open(i), psi); }
static HRESULT WINAPI open_GetFolder(IFileOpenDialog *i, IShellItem **ppsi) { return dlg_get_folder(from_open(i), ppsi); }
static HRESULT WINAPI open_GetCurrentSelection(IFileOpenDialog *i, IShellItem **ppsi) { return dlg_get_result(from_open(i), ppsi); }
static HRESULT WINAPI open_SetFileName(IFileOpenDialog *i, LPCWSTR s) { set_wstr(&from_open(i)->file_name, s); return S_OK; }
static HRESULT WINAPI open_GetFileName(IFileOpenDialog *i, LPWSTR *out) {
    NativeFileDialog *self = from_open(i);
    if (!out) return E_POINTER;
    const WCHAR *src = (self->result_count > 0 && self->results[0]) ? self->results[0] : (self->file_name ? self->file_name : L"");
    size_t bytes = (wcslen(src) + 1) * sizeof(WCHAR);
    *out = (WCHAR *)CoTaskMemAlloc(bytes);
    if (!*out) return E_OUTOFMEMORY;
    memcpy(*out, src, bytes);
    return S_OK;
}
static HRESULT WINAPI open_SetTitle(IFileOpenDialog *i, LPCWSTR s) { set_wstr(&from_open(i)->title, s); return S_OK; }
static HRESULT WINAPI open_SetOkButtonLabel(IFileOpenDialog *i, LPCWSTR s) { (void)i; (void)s; return S_OK; }
static HRESULT WINAPI open_SetFileNameLabel(IFileOpenDialog *i, LPCWSTR s) { (void)i; (void)s; return S_OK; }
static HRESULT WINAPI open_GetResult(IFileOpenDialog *i, IShellItem **ppsi) { return dlg_get_result(from_open(i), ppsi); }
static HRESULT WINAPI open_AddPlace(IFileOpenDialog *i, IShellItem *p, FDAP a) { (void)i; (void)p; (void)a; return S_OK; }
static HRESULT WINAPI open_SetDefaultExtension(IFileOpenDialog *i, LPCWSTR s) { set_wstr(&from_open(i)->default_ext, s); return S_OK; }
static HRESULT WINAPI open_Close(IFileOpenDialog *i, HRESULT hr) { (void)i; (void)hr; return S_OK; }
static HRESULT WINAPI open_SetClientGuid(IFileOpenDialog *i, REFGUID g) { (void)i; (void)g; return S_OK; }
static HRESULT WINAPI open_ClearClientData(IFileOpenDialog *i) { (void)i; return S_OK; }
static HRESULT WINAPI open_SetFilter(IFileOpenDialog *i, IShellItemFilter *f) { (void)i; (void)f; return S_OK; }
static HRESULT WINAPI open_GetResults(IFileOpenDialog *i, IShellItemArray **a) { return dlg_get_results(from_open(i), a); }
static HRESULT WINAPI open_GetSelectedItems(IFileOpenDialog *i, IShellItemArray **a) { return dlg_get_results(from_open(i), a); }

static IFileOpenDialogVtbl g_open_vtbl = {
    open_QueryInterface,
    open_AddRef,
    open_Release,
    open_Show,
    open_SetFileTypes,
    open_SetFileTypeIndex,
    open_GetFileTypeIndex,
    open_Advise,
    open_Unadvise,
    open_SetOptions,
    open_GetOptions,
    open_SetDefaultFolder,
    open_SetFolder,
    open_GetFolder,
    open_GetCurrentSelection,
    open_SetFileName,
    open_GetFileName,
    open_SetTitle,
    open_SetOkButtonLabel,
    open_SetFileNameLabel,
    open_GetResult,
    open_AddPlace,
    open_SetDefaultExtension,
    open_Close,
    open_SetClientGuid,
    open_ClearClientData,
    open_SetFilter,
    open_GetResults,
    open_GetSelectedItems,
};

/* ---- IFileSaveDialog vtable thunks ---- */
static HRESULT WINAPI save_QueryInterface(IFileSaveDialog *i, REFIID r, void **p) { return dlg_query_interface(from_save(i), r, p); }
static ULONG WINAPI save_AddRef(IFileSaveDialog *i) { return dlg_add_ref(from_save(i)); }
static ULONG WINAPI save_Release(IFileSaveDialog *i) { return dlg_release(from_save(i)); }
static HRESULT WINAPI save_Show(IFileSaveDialog *i, HWND h) { return dlg_show(from_save(i), h); }
static HRESULT WINAPI save_SetFileTypes(IFileSaveDialog *i, UINT c, const COMDLG_FILTERSPEC *r) { return dlg_set_file_types(from_save(i), c, r); }
static HRESULT WINAPI save_SetFileTypeIndex(IFileSaveDialog *i, UINT idx) { from_save(i)->file_type_index = idx; return S_OK; }
static HRESULT WINAPI save_GetFileTypeIndex(IFileSaveDialog *i, UINT *idx) { if (!idx) return E_POINTER; *idx = from_save(i)->file_type_index ? from_save(i)->file_type_index : 1; return S_OK; }
static HRESULT WINAPI save_Advise(IFileSaveDialog *i, IFileDialogEvents *e, DWORD *c) { return dlg_advise(from_save(i), e, c); }
static HRESULT WINAPI save_Unadvise(IFileSaveDialog *i, DWORD c) { return dlg_unadvise(from_save(i), c); }
static HRESULT WINAPI save_SetOptions(IFileSaveDialog *i, FILEOPENDIALOGOPTIONS o) { from_save(i)->options = o; return S_OK; }
static HRESULT WINAPI save_GetOptions(IFileSaveDialog *i, FILEOPENDIALOGOPTIONS *o) { if (!o) return E_POINTER; *o = from_save(i)->options; return S_OK; }
static HRESULT WINAPI save_SetDefaultFolder(IFileSaveDialog *i, IShellItem *psi) { return dlg_set_folder_item(from_save(i), psi); }
static HRESULT WINAPI save_SetFolder(IFileSaveDialog *i, IShellItem *psi) { return dlg_set_folder_item(from_save(i), psi); }
static HRESULT WINAPI save_GetFolder(IFileSaveDialog *i, IShellItem **ppsi) { return dlg_get_folder(from_save(i), ppsi); }
static HRESULT WINAPI save_GetCurrentSelection(IFileSaveDialog *i, IShellItem **ppsi) { return dlg_get_result(from_save(i), ppsi); }
static HRESULT WINAPI save_SetFileName(IFileSaveDialog *i, LPCWSTR s) { set_wstr(&from_save(i)->file_name, s); return S_OK; }
static HRESULT WINAPI save_GetFileName(IFileSaveDialog *i, LPWSTR *out) {
    NativeFileDialog *self = from_save(i);
    if (!out) return E_POINTER;
    const WCHAR *src = (self->result_count > 0 && self->results[0]) ? self->results[0] : (self->file_name ? self->file_name : L"");
    size_t bytes = (wcslen(src) + 1) * sizeof(WCHAR);
    *out = (WCHAR *)CoTaskMemAlloc(bytes);
    if (!*out) return E_OUTOFMEMORY;
    memcpy(*out, src, bytes);
    return S_OK;
}
static HRESULT WINAPI save_SetTitle(IFileSaveDialog *i, LPCWSTR s) { set_wstr(&from_save(i)->title, s); return S_OK; }
static HRESULT WINAPI save_SetOkButtonLabel(IFileSaveDialog *i, LPCWSTR s) { (void)i; (void)s; return S_OK; }
static HRESULT WINAPI save_SetFileNameLabel(IFileSaveDialog *i, LPCWSTR s) { (void)i; (void)s; return S_OK; }
static HRESULT WINAPI save_GetResult(IFileSaveDialog *i, IShellItem **ppsi) { return dlg_get_result(from_save(i), ppsi); }
static HRESULT WINAPI save_AddPlace(IFileSaveDialog *i, IShellItem *p, FDAP a) { (void)i; (void)p; (void)a; return S_OK; }
static HRESULT WINAPI save_SetDefaultExtension(IFileSaveDialog *i, LPCWSTR s) { set_wstr(&from_save(i)->default_ext, s); return S_OK; }
static HRESULT WINAPI save_Close(IFileSaveDialog *i, HRESULT hr) { (void)i; (void)hr; return S_OK; }
static HRESULT WINAPI save_SetClientGuid(IFileSaveDialog *i, REFGUID g) { (void)i; (void)g; return S_OK; }
static HRESULT WINAPI save_ClearClientData(IFileSaveDialog *i) { (void)i; return S_OK; }
static HRESULT WINAPI save_SetFilter(IFileSaveDialog *i, IShellItemFilter *f) { (void)i; (void)f; return S_OK; }
static HRESULT WINAPI save_SetSaveAsItem(IFileSaveDialog *i, IShellItem *psi) {
    NativeFileDialog *self = from_save(i);
    if (!psi) return S_OK;
    LPWSTR path = NULL;
    if (SUCCEEDED(IShellItem_GetDisplayName(psi, SIGDN_FILESYSPATH, &path)) && path) {
        const WCHAR *slash = wcsrchr(path, L'\\');
        if (slash) {
            set_wstr(&self->file_name, slash + 1);
            size_t len = (size_t)(slash - path);
            WCHAR *dir = (WCHAR *)malloc((len + 2) * sizeof(WCHAR));
            if (dir) {
                memcpy(dir, path, len * sizeof(WCHAR));
                if (len == 2 && dir[1] == L':') dir[len++] = L'\\';
                dir[len] = L'\0';
                set_wstr(&self->folder, dir);
                free(dir);
            }
        }
        CoTaskMemFree(path);
    }
    return S_OK;
}
static HRESULT WINAPI save_SetProperties(IFileSaveDialog *i, IPropertyStore *p) { (void)i; (void)p; return S_OK; }
static HRESULT WINAPI save_SetCollectedProperties(IFileSaveDialog *i, IPropertyDescriptionList *l, BOOL b) { (void)i; (void)l; (void)b; return S_OK; }
static HRESULT WINAPI save_GetProperties(IFileSaveDialog *i, IPropertyStore **p) { (void)i; if (p) *p = NULL; return E_NOTIMPL; }
static HRESULT WINAPI save_ApplyProperties(IFileSaveDialog *i, IShellItem *a, IPropertyStore *b, HWND c, IFileOperationProgressSink *d) { (void)i; (void)a; (void)b; (void)c; (void)d; return S_OK; }

static IFileSaveDialogVtbl g_save_vtbl = {
    save_QueryInterface,
    save_AddRef,
    save_Release,
    save_Show,
    save_SetFileTypes,
    save_SetFileTypeIndex,
    save_GetFileTypeIndex,
    save_Advise,
    save_Unadvise,
    save_SetOptions,
    save_GetOptions,
    save_SetDefaultFolder,
    save_SetFolder,
    save_GetFolder,
    save_GetCurrentSelection,
    save_SetFileName,
    save_GetFileName,
    save_SetTitle,
    save_SetOkButtonLabel,
    save_SetFileNameLabel,
    save_GetResult,
    save_AddPlace,
    save_SetDefaultExtension,
    save_Close,
    save_SetClientGuid,
    save_ClearClientData,
    save_SetFilter,
    save_SetSaveAsItem,
    save_SetProperties,
    save_SetCollectedProperties,
    save_GetProperties,
    save_ApplyProperties,
};

/* --------------------------------------------------------------------------
 * IClassFactory + DLL entry points
 * -------------------------------------------------------------------------- */
typedef struct {
    IClassFactory iface;
    BOOL is_save;
} DialogClassFactory;

static HRESULT WINAPI cf_QueryInterface(IClassFactory *iface, REFIID riid, void **ppv)
{
    if (!ppv)
        return E_POINTER;
    if (IsEqualIID(riid, &IID_IUnknown) || IsEqualIID(riid, &IID_IClassFactory)) {
        *ppv = iface;
        return S_OK;
    }
    *ppv = NULL;
    return E_NOINTERFACE;
}

static ULONG WINAPI cf_AddRef(IClassFactory *iface) { (void)iface; return 2; }
static ULONG WINAPI cf_Release(IClassFactory *iface) { (void)iface; return 1; }

static HRESULT WINAPI cf_CreateInstance(IClassFactory *iface, IUnknown *outer, REFIID riid, void **ppv)
{
    DialogClassFactory *cf = (DialogClassFactory *)iface;
    if (!ppv)
        return E_POINTER;
    *ppv = NULL;
    if (outer)
        return CLASS_E_NOAGGREGATION;

    NativeFileDialog *dlg = (NativeFileDialog *)calloc(1, sizeof(NativeFileDialog));
    if (!dlg)
        return E_OUTOFMEMORY;

    dlg->open_iface.lpVtbl = &g_open_vtbl;
    dlg->save_iface.lpVtbl = &g_save_vtbl;
    dlg->ref = 1;
    dlg->is_save = cf->is_save;
    dlg->file_type_index = 1;
    InterlockedIncrement(&g_lock_count);

    HRESULT hr = dlg_query_interface(dlg, riid, ppv);
    dlg_release(dlg);
    return hr;
}

static HRESULT WINAPI cf_LockServer(IClassFactory *iface, BOOL lock)
{
    (void)iface;
    if (lock)
        InterlockedIncrement(&g_lock_count);
    else
        InterlockedDecrement(&g_lock_count);
    return S_OK;
}

static IClassFactoryVtbl g_cf_vtbl = {
    cf_QueryInterface,
    cf_AddRef,
    cf_Release,
    cf_CreateInstance,
    cf_LockServer,
};

static DialogClassFactory g_open_cf = { { &g_cf_vtbl }, FALSE };
static DialogClassFactory g_save_cf = { { &g_cf_vtbl }, TRUE };

__declspec(dllexport) HRESULT WINAPI DllGetClassObject(REFCLSID rclsid, REFIID riid, void **ppv)
{
    /* Fallback to Wine's builtin comdlg32.dll if native file dialog is disabled via env var */
    WCHAR disabled[16];
    if (GetEnvironmentVariableW(L"LINE_NATIVE_FILE_DIALOG", disabled, ARRAYSIZE(disabled)) > 0
        && (wcscmp(disabled, L"0") == 0 || _wcsicmp(disabled, L"false") == 0)) {
        HMODULE mod = LoadLibraryW(L"comdlg32.dll");
        if (mod) {
            typedef HRESULT (WINAPI *get_co_fn)(REFCLSID, REFIID, void **);
            get_co_fn fn = (get_co_fn)(void *)GetProcAddress(mod, "DllGetClassObject");
            if (fn)
                return fn(rclsid, riid, ppv);
        }
    }

    if (IsEqualCLSID(rclsid, &CLSID_FileOpenDialog))
        return cf_QueryInterface(&g_open_cf.iface, riid, ppv);
    if (IsEqualCLSID(rclsid, &CLSID_FileSaveDialog))
        return cf_QueryInterface(&g_save_cf.iface, riid, ppv);

    if (ppv)
        *ppv = NULL;
    return CLASS_E_CLASSNOTAVAILABLE;
}

__declspec(dllexport) HRESULT WINAPI DllCanUnloadNow(void)
{
    return (g_lock_count == 0) ? S_OK : S_FALSE;
}

BOOL WINAPI DllMain(HINSTANCE inst, DWORD reason, void *reserved)
{
    (void)reserved;
    if (reason == DLL_PROCESS_ATTACH)
        DisableThreadLibraryCalls(inst);
    return TRUE;
}
