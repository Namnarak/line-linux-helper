/*
 * Ported from Premkub06/line-desktop-nix (MIT License).
 *
 * explorer.exe shim:
 * - Forwards /desktop, /factory, and empty invocations to explorer_real.exe.
 * - Routes /select and path arguments to $LINE_XDG_OPEN_BIN via start.exe /unix.
 */
#include <windows.h>
#include <shellapi.h>
#include <wchar.h>

__attribute__((used)) static const char helper_marker[] = "line-linux-helper-explorer-shim";

static int starts_with_ci(const WCHAR *s, const WCHAR *prefix)
{
    while (*prefix) {
        WCHAR a = *s++, b = *prefix++;
        if (a >= L'A' && a <= L'Z') a += 32;
        if (b >= L'A' && b <= L'Z') b += 32;
        if (a != b)
            return 0;
    }
    return 1;
}

static int run_and_wait(const WCHAR *app, WCHAR *cmdline, DWORD flags)
{
    STARTUPINFOW si;
    PROCESS_INFORMATION pi;

    ZeroMemory(&si, sizeof(si));
    si.cb = sizeof(si);
    ZeroMemory(&pi, sizeof(pi));

    if (!CreateProcessW(app, cmdline, NULL, NULL, FALSE, flags, NULL, NULL, &si, &pi))
        return 1;

    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD code = 0;
    GetExitCodeProcess(pi.hProcess, &code);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    return (int)code;
}

static void append_quoted(WCHAR *dst, size_t cap, const WCHAR *arg)
{
    size_t len = wcslen(dst);
    if (len + 3 >= cap)
        return;
    dst[len++] = L' ';
    dst[len++] = L'"';
    while (*arg && len + 2 < cap) {
        if (*arg == L'"') {
            if (len + 3 >= cap)
                break;
            dst[len++] = L'\\';
        }
        dst[len++] = *arg++;
    }
    dst[len++] = L'"';
    dst[len] = L'\0';
}

int WINAPI wWinMain(HINSTANCE inst, HINSTANCE prev, LPWSTR cmd, int show)
{
    (void)inst; (void)prev; (void)cmd; (void)show;

    int argc = 0;
    LPWSTR *argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    /* Keep Wine's virtual desktop/factory shell, but a bare Explorer launch
       is the Windows "open file manager" action and belongs to the host DE. */
    int forward_real = 0;

    if (argv) {
        for (int i = 1; i < argc; i++) {
            if (starts_with_ci(argv[i], L"/desktop") || starts_with_ci(argv[i], L"/factory")) {
                forward_real = 1;
                break;
            }
        }
    }

    WCHAR opener[1024];
    DWORD opener_len = GetEnvironmentVariableW(L"LINE_XDG_OPEN_BIN", opener, ARRAYSIZE(opener));
    if (forward_real || opener_len == 0 || opener_len >= ARRAYSIZE(opener)) {
        WCHAR full_cmd[4096];
        wcsncpy(full_cmd, GetCommandLineW(), ARRAYSIZE(full_cmd) - 1);
        full_cmd[ARRAYSIZE(full_cmd) - 1] = L'\0';
        if (argv)
            LocalFree(argv);
        return run_and_wait(L"C:\\windows\\system32\\explorer_real.exe", full_cmd, 0);
    }

    WCHAR unix_cmd[8192];
    wcsncpy(unix_cmd, L"C:\\windows\\system32\\start.exe /unix", ARRAYSIZE(unix_cmd) - 1);
    unix_cmd[ARRAYSIZE(unix_cmd) - 1] = L'\0';
    append_quoted(unix_cmd, ARRAYSIZE(unix_cmd), opener);
    for (int i = 1; i < argc; i++)
        append_quoted(unix_cmd, ARRAYSIZE(unix_cmd), argv[i]);

    LocalFree(argv);
    return run_and_wait(L"C:\\windows\\system32\\start.exe", unix_cmd, CREATE_NO_WINDOW);
}
