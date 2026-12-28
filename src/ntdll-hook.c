/*
 * Replaces Wine's ntdll system call stubs in LINE.exe, for image-mapping.c and
 * zone-identifier.c.
 */
#include <windows.h>
#include <string.h>

enum { STUB_SIZE = 32, STUB_NUMBER = 4 };

/* Wine's x64 syscall stub. It has no relative operands that leave the stub, so a
 * copy runs anywhere. Bytes 4 to 7 hold the syscall number. */
static const unsigned char stub_shape[STUB_SIZE] = {
    0x4c, 0x8b, 0xd1, 0xb8, 0, 0, 0, 0, 0xf6, 0x04, 0x25, 0x08, 0x03, 0xfe, 0x7f, 0x01,
    0x75, 0x03, 0x0f, 0x05, 0xc3, 0xeb, 0x01, 0xc3, 0xff, 0x14, 0x25, 0x00, 0x10, 0xfe, 0x7f, 0xc3
};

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

/* Only LINE.exe needs the hooks, and it has a single thread when this DLL loads.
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

/* Points an ntdll system call at hook and stores the original in *real. Does nothing
 * outside LINE.exe or on an unknown Wine build. Call only from DllMain. */
void hook_ntdll(const char *name, void *hook, void **real)
{
    unsigned char *code = (unsigned char *)(void *)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), name);
    HMODULE self;
    void *copy;
    DWORD old;

    /* An unknown stub means a different Wine build: leave it alone. */
    if (!is_line_exe() || !code || !is_known_stub(code))
        return;
    if (!GetModuleHandleExW(GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | GET_MODULE_HANDLE_EX_FLAG_PIN,
                            (const WCHAR *)hook, &self))
        return;
    if (!(copy = VirtualAlloc(NULL, STUB_SIZE, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE)))
        return;
    memcpy(copy, code, STUB_SIZE);
    if (!VirtualProtect(copy, STUB_SIZE, PAGE_EXECUTE_READ, &old)) {
        VirtualFree(copy, 0, MEM_RELEASE);
        return;
    }
    *real = copy;
    write_jump(code, hook);
}
