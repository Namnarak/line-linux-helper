/*
 * NtQueryInformationProcess(ProcessImageFileMapping) for LINE on Wine, part of the
 * dwrite.dll shim because LINE.exe already loads it.
 *
 * LINE 26.7 asks whether a file handle is the executable a process was started
 * from, before it accepts a pipe connection from its photo viewer, call window or
 * updater. Wine 11.23 and 12.0-rc3 answer STATUS_INVALID_INFO_CLASS
 * (https://bugs.winehq.org/show_bug.cgi?id=61040), LINE drops the connection and
 * no viewer opens.
 *
 * Results follow the Windows run recorded in that bug: STATUS_SUCCESS with return
 * length 0 for the running image, STATUS_UNSUCCESSFUL for any other file. Windows
 * compares the mapped image. This compares the file now at the image path. If the
 * executable is replaced after the process started, the new file is accepted and the
 * original is refused, so this keeps LINE working but is weaker than on Windows.
 */
#include <windows.h>
#include <string.h>

#define ST_SUCCESS              ((LONG)0x00000000L)
#define ST_UNSUCCESSFUL         ((LONG)0xC0000001L)
#define ST_INVALID_INFO_CLASS   ((LONG)0xC0000003L)
#define ST_INFO_LENGTH_MISMATCH ((LONG)0xC0000004L)

enum { PROCESS_IMAGE_FILE_MAPPING = 44, STUB_SIZE = 32, STUB_NUMBER = 4 };

typedef LONG (WINAPI *query_fn)(HANDLE, int, void *, ULONG, ULONG *);

/* Wine's x64 syscall stub. It has no relative operands that leave the stub, so a
 * copy runs anywhere. Bytes 4 to 7 hold the syscall number. */
static const unsigned char stub_shape[STUB_SIZE] = {
    0x4c, 0x8b, 0xd1, 0xb8, 0, 0, 0, 0, 0xf6, 0x04, 0x25, 0x08, 0x03, 0xfe, 0x7f, 0x01,
    0x75, 0x03, 0x0f, 0x05, 0xc3, 0xeb, 0x01, 0xc3, 0xff, 0x14, 0x25, 0x00, 0x10, 0xfe, 0x7f, 0xc3
};

static query_fn real_query;

static BOOL same_file(HANDLE a, HANDLE b)
{
    BY_HANDLE_FILE_INFORMATION x, y;

    return GetFileInformationByHandle(a, &x) && GetFileInformationByHandle(b, &y)
        && x.dwVolumeSerialNumber == y.dwVolumeSerialNumber
        && x.nFileIndexHigh == y.nFileIndexHigh && x.nFileIndexLow == y.nFileIndexLow;
}

static LONG compare_image(HANDLE process, HANDLE file)
{
    WCHAR path[2048];
    DWORD len = ARRAYSIZE(path);
    HANDLE image;
    LONG status;

    if (!QueryFullProcessImageNameW(process, 0, path, &len))
        return ST_UNSUCCESSFUL;
    image = CreateFileW(path, FILE_READ_ATTRIBUTES,
                        FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE,
                        NULL, OPEN_EXISTING, 0, NULL);
    if (image == INVALID_HANDLE_VALUE)
        return ST_UNSUCCESSFUL;
    status = same_file(image, file) ? ST_SUCCESS : ST_UNSUCCESSFUL;
    CloseHandle(image);
    return status;
}

static LONG WINAPI hook_query(HANDLE process, int cls, void *info, ULONG size, ULONG *ret_len)
{
    LONG status = real_query(process, cls, info, size, ret_len);
    DWORD last_error;

    if (cls != PROCESS_IMAGE_FILE_MAPPING || status != ST_INVALID_INFO_CLASS)
        return status;
    if (size != sizeof(HANDLE) || !info)
        return ST_INFO_LENGTH_MISMATCH;
    last_error = GetLastError();
    status = compare_image(process, *(HANDLE *)info);
    SetLastError(last_error);
    if (status == ST_SUCCESS && ret_len)
        *ret_len = 0;
    return status;
}

static BOOL is_known_stub(const unsigned char *code)
{
    return !((ULONG_PTR)code & 15)
        && !memcmp(code, stub_shape, STUB_NUMBER)
        && !memcmp(code + STUB_NUMBER + 4, stub_shape + STUB_NUMBER + 4, STUB_SIZE - STUB_NUMBER - 4);
}

/* Replaces the first 16 bytes in one atomic write. A thread already past the first
 * instruction would break, so the process must have no other thread yet. */
static void write_jump(unsigned char *code, void *target)
{
    unsigned __int128 seen, jump;
    DWORD old;

    memcpy(&seen, code, sizeof(seen));
    jump = seen;
    memcpy(&jump, "\x48\xb8", 2);                                    /* mov rax, target */
    memcpy((char *)&jump + 2, &target, sizeof(target));
    memcpy((char *)&jump + 10, "\xff\xe0", 2);                       /* jmp rax */
    if (!VirtualProtect(code, sizeof(jump), PAGE_EXECUTE_READWRITE, &old))
        return;
    (void)__sync_bool_compare_and_swap((unsigned __int128 *)(void *)code, seen, jump);
    VirtualProtect(code, sizeof(jump), old, &old);
    FlushInstructionCache(GetCurrentProcess(), code, sizeof(jump));
}

/* Only LINE.exe makes the query, and it has a single thread when this DLL loads.
 * LineCall.exe already has a second one, so write_jump is not safe there. */
static BOOL is_line_exe(void)
{
    WCHAR path[2048];
    DWORD len = GetModuleFileNameW(NULL, path, ARRAYSIZE(path));
    const WCHAR *name;

    if (!len || len >= ARRAYSIZE(path))
        return FALSE;
    name = wcsrchr(path, L'\\');
    return name && !lstrcmpiW(name + 1, L"LINE.exe");
}

/* Called once, from the shim's DllMain. */
void install_image_mapping(void)
{
    unsigned char *code = (unsigned char *)(void *)GetProcAddress(GetModuleHandleW(L"ntdll.dll"),
                                                                  "NtQueryInformationProcess");
    HMODULE self;
    void *copy;
    DWORD old;

    /* An unknown stub means a different Wine build: leave it alone. */
    if (!is_line_exe() || !code || !is_known_stub(code))
        return;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                            (const WCHAR *)(void *)hook_query, &self))
        return;
    if (!(copy = VirtualAlloc(NULL, STUB_SIZE, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE)))
        return;
    memcpy(copy, code, STUB_SIZE);
    if (!VirtualProtect(copy, STUB_SIZE, PAGE_EXECUTE_READ, &old)) {
        VirtualFree(copy, 0, MEM_RELEASE);
        return;
    }
    real_query = (query_fn)copy;
    write_jump(code, (void *)hook_query);
}
