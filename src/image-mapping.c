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

void hook_ntdll(const char *name, void *hook, void **real); /* ntdll-hook.c */

#define ST_SUCCESS              ((LONG)0x00000000L)
#define ST_UNSUCCESSFUL         ((LONG)0xC0000001L)
#define ST_INVALID_INFO_CLASS   ((LONG)0xC0000003L)
#define ST_INFO_LENGTH_MISMATCH ((LONG)0xC0000004L)

enum { PROCESS_IMAGE_FILE_MAPPING = 44 };

typedef LONG (WINAPI *query_fn)(HANDLE, int, void *, ULONG, ULONG *);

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

/* Called once, from the shim's DllMain. */
void install_image_mapping(void)
{
    hook_ntdll("NtQueryInformationProcess", (void *)hook_query, (void **)&real_query);
}
