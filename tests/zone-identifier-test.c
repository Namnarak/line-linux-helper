/*
 * Checks src/zone-identifier.c in a LINE prefix where install_emoji has run: a photo
 * can be saved, its Zone.Identifier cannot. Exit 0: all checks passed.
 *
 * The DLL refuses the name in LINE.exe only, so the test must have that name.
 *
 *   mkdir -p /tmp/t && x86_64-w64-mingw32-gcc -municode -O2 -o /tmp/t/LINE.exe tests/zone-identifier-test.c
 *   WINEPREFIX=<prefix> WINEDLLOVERRIDES=dwrite=n,b wine /tmp/t/LINE.exe   # exit 0
 *   WINEPREFIX=<prefix> WINEDLLOVERRIDES=dwrite=b wine /tmp/t/LINE.exe     # exit 1, Wine alone
 */
#include <windows.h>
#include <stdio.h>

static int failures;

static void check(const char *name, const WCHAR *path, DWORD want)
{
    HANDLE file = CreateFileW(path, GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, 0, NULL);
    DWORD got = file == INVALID_HANDLE_VALUE ? GetLastError() : ERROR_SUCCESS;

    if (file != INVALID_HANDLE_VALUE) {
        CloseHandle(file);
        DeleteFileW(path);
    }
    printf("%s %s: got error %lu want %lu\n", got == want ? "PASS" : "FAIL", name, got, want);
    failures += got != want;
}

int wmain(void)
{
    if (!LoadLibraryW(L"dwrite.dll")) {
        printf("cannot load dwrite.dll: %lu\n", GetLastError());
        return 2;
    }
    check("photo", L"C:\\zone-test.jpg", ERROR_SUCCESS);
    check("Zone.Identifier", L"C:\\zone-test.jpg:Zone.Identifier", ERROR_INVALID_NAME);
    check("other case", L"C:\\zone-test.jpg:zone.identifier", ERROR_INVALID_NAME);
    check("similar name", L"C:\\zone-test.Zone.Identifier", ERROR_SUCCESS);
    printf("%d failure(s)\n", failures);
    return failures != 0;
}
