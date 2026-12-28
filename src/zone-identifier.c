/*
 * Refuses "photo.jpg:Zone.Identifier" in LINE.exe.
 *
 * LINE marks every download as coming from the internet by writing the NTFS stream
 * Zone.Identifier. Linux file systems have no streams, so Wine 11.23 creates a second,
 * visible file with that name next to each photo. The answer here is the one an NTFS
 * stream gets on a file system without streams, STATUS_OBJECT_NAME_INVALID.
 */
#include <windows.h>
#include <winternl.h>

void hook_ntdll(const char *name, void *hook, void **real); /* ntdll-hook.c */

#define ST_OBJECT_NAME_INVALID ((LONG)0xC0000033L)

typedef LONG (WINAPI *create_file_fn)(HANDLE *, ACCESS_MASK, OBJECT_ATTRIBUTES *, IO_STATUS_BLOCK *,
                                      LARGE_INTEGER *, ULONG, ULONG, ULONG, ULONG, void *, ULONG);

static create_file_fn real_create_file;

static BOOL is_zone_identifier(const OBJECT_ATTRIBUTES *attr)
{
    static const WCHAR suffix[] = L":Zone.Identifier";
    const int want = ARRAYSIZE(suffix) - 1;
    const UNICODE_STRING *name = attr ? attr->ObjectName : NULL;
    int len = name ? name->Length / (int)sizeof(WCHAR) : 0;

    return len > want
        && CompareStringOrdinal(name->Buffer + len - want, want, suffix, want, TRUE) == CSTR_EQUAL;
}

static LONG WINAPI hook_create_file(HANDLE *out, ACCESS_MASK access, OBJECT_ATTRIBUTES *attr,
                                    IO_STATUS_BLOCK *io, LARGE_INTEGER *size, ULONG attributes,
                                    ULONG share, ULONG disposition, ULONG options, void *ea,
                                    ULONG ea_len)
{
    if (is_zone_identifier(attr))
        return ST_OBJECT_NAME_INVALID;
    return real_create_file(out, access, attr, io, size, attributes, share, disposition, options,
                            ea, ea_len);
}

/* Called once, from the shim's DllMain. */
void install_zone_identifier(void)
{
    hook_ntdll("NtCreateFile", (void *)hook_create_file, (void **)&real_create_file);
}
