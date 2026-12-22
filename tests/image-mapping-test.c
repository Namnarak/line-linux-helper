/*
 * Checks src/image-mapping.c in a LINE prefix where install_emoji has run.
 * The results for the running image and for another file are the Windows ones
 * recorded in WineHQ bug 61040. Exit 0: all checks passed.
 *
 * The DLL answers the query in LINE.exe only, so the test must have that name.
 *
 *   mkdir -p /tmp/t && x86_64-w64-mingw32-gcc -municode -O2 -o /tmp/t/LINE.exe tests/image-mapping-test.c
 *   WINEPREFIX=<prefix> WINEDLLOVERRIDES=dwrite=n,b wine /tmp/t/LINE.exe   # exit 0
 *   WINEPREFIX=<prefix> WINEDLLOVERRIDES=dwrite=b wine /tmp/t/LINE.exe     # exit 1, Wine alone
 */
#include <windows.h>
#include <stdio.h>

typedef LONG (WINAPI *query_fn)(HANDLE, int, void *, ULONG, ULONG *);

static query_fn query;
static int failures;

static HANDLE open_exec(const WCHAR *path)
{
    HANDLE r = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING,
                           FILE_FLAG_OPEN_REPARSE_POINT, NULL);
    HANDLE x = ReOpenFile(r, FILE_EXECUTE, FILE_SHARE_READ, 0);

    CloseHandle(r);
    return x;
}

static void check(const char *name, HANDLE process, HANDLE file, ULONG size, LONG want)
{
    HANDLE arg = file;
    ULONG len = 0xdeadbeef;
    LONG got = query(process, 44, &arg, size, &len);
    int ok = got == want && arg == file && (want || !len);

    printf("%s %s: got %08lx want %08lx len %lx\n", ok ? "PASS" : "FAIL", name, got, want, len);
    failures += !ok;
}

int wmain(void)
{
    WCHAR self[MAX_PATH], cmd[] = L"C:\\windows\\system32\\cmd.exe";
    STARTUPINFOW si = {.cb = sizeof(si)};
    PROCESS_INFORMATION pi;
    HANDLE own, other;
    ULONG_PTR basic[6];

    if (!LoadLibraryW(L"dwrite.dll")) {
        printf("cannot load dwrite.dll: %lu\n", GetLastError());
        return 2;
    }
    query = (query_fn)(void *)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "NtQueryInformationProcess");
    GetModuleFileNameW(NULL, self, MAX_PATH);
    own = open_exec(self);
    other = open_exec(cmd);
    check("own image", GetCurrentProcess(), own, sizeof(HANDLE), 0);
    check("other file", GetCurrentProcess(), other, sizeof(HANDLE), (LONG)0xC0000001);
    check("wrong size", GetCurrentProcess(), own, 4, (LONG)0xC0000004);
    if (CreateProcessW(cmd, NULL, NULL, NULL, FALSE, CREATE_SUSPENDED | CREATE_NO_WINDOW, NULL, NULL, &si, &pi)) {
        check("child, its image", pi.hProcess, other, sizeof(HANDLE), 0);
        check("child, wrong file", pi.hProcess, own, sizeof(HANDLE), (LONG)0xC0000001);
        TerminateProcess(pi.hProcess, 0);
    } else {
        failures++;
    }
    if (query(GetCurrentProcess(), 0, basic, sizeof(basic), NULL) || basic[4] != GetCurrentProcessId()) {
        printf("FAIL other classes still work\n");
        failures++;
    }
    printf("%d failure(s)\n", failures);
    return failures != 0;
}
