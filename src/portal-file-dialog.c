/*
 * Ported from Premkub06/line-desktop-nix (MIT License).
 *
 * XDG Desktop Portal FileChooser CLI helper (org.freedesktop.portal.FileChooser).
 *
 * Usage:
 *   line-portal-file-dialog <mode> <title> <start_dir> <default_name> <raw_filters>
 *
 * Modes: open | open-multi | folder | save
 * Exit codes:
 *   0 = request handled (selected paths on stdout, or empty if cancelled)
 *   2 = portal unavailable or D-Bus error
 */
#define _POSIX_C_SOURCE 200809L

#include <ctype.h>
#include <dbus/dbus.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

static void append_dict_string(DBusMessageIter *dict, const char *key, const char *val)
{
    DBusMessageIter entry, variant;
    dbus_message_iter_open_container(dict, DBUS_TYPE_DICT_ENTRY, NULL, &entry);
    dbus_message_iter_append_basic(&entry, DBUS_TYPE_STRING, &key);
    dbus_message_iter_open_container(&entry, DBUS_TYPE_VARIANT, "s", &variant);
    dbus_message_iter_append_basic(&variant, DBUS_TYPE_STRING, &val);
    dbus_message_iter_close_container(&entry, &variant);
    dbus_message_iter_close_container(dict, &entry);
}

static void append_dict_bool(DBusMessageIter *dict, const char *key, dbus_bool_t val)
{
    DBusMessageIter entry, variant;
    dbus_message_iter_open_container(dict, DBUS_TYPE_DICT_ENTRY, NULL, &entry);
    dbus_message_iter_append_basic(&entry, DBUS_TYPE_STRING, &key);
    dbus_message_iter_open_container(&entry, DBUS_TYPE_VARIANT, "b", &variant);
    dbus_message_iter_append_basic(&variant, DBUS_TYPE_BOOLEAN, &val);
    dbus_message_iter_close_container(&entry, &variant);
    dbus_message_iter_close_container(dict, &entry);
}

static void append_dict_byte_array(DBusMessageIter *dict, const char *key, const char *path)
{
    DBusMessageIter entry, variant, arr;
    const unsigned char *bytes = (const unsigned char *)path;
    int len = (int)strlen(path) + 1; /* XDG FileChooser spec requires NUL-terminated ay */

    dbus_message_iter_open_container(dict, DBUS_TYPE_DICT_ENTRY, NULL, &entry);
    dbus_message_iter_append_basic(&entry, DBUS_TYPE_STRING, &key);
    dbus_message_iter_open_container(&entry, DBUS_TYPE_VARIANT, "ay", &variant);
    dbus_message_iter_open_container(&variant, DBUS_TYPE_ARRAY, "y", &arr);
    dbus_message_iter_append_fixed_array(&arr, DBUS_TYPE_BYTE, &bytes, len);
    dbus_message_iter_close_container(&variant, &arr);
    dbus_message_iter_close_container(&entry, &variant);
    dbus_message_iter_close_container(dict, &entry);
}

static char *trim_whitespace(char *s)
{
    while (*s && isspace((unsigned char)*s))
        s++;
    size_t n = strlen(s);
    while (n > 0 && isspace((unsigned char)s[n - 1]))
        s[--n] = '\0';
    return s;
}

static void append_dict_filters(DBusMessageIter *dict, const char *raw_filters)
{
    if (!raw_filters || !*raw_filters)
        return;

    char *copy = strdup(raw_filters);
    if (!copy)
        return;

    /* Quick pre-check: ensure at least one valid "Name|spec" line exists */
    int has_any = 0;
    for (const char *p = raw_filters; *p; p++) {
        if (*p == '|') {
            has_any = 1;
            break;
        }
    }
    if (!has_any) {
        free(copy);
        return;
    }

    DBusMessageIter entry, variant, filters_arr;
    const char *key = "filters";
    dbus_message_iter_open_container(dict, DBUS_TYPE_DICT_ENTRY, NULL, &entry);
    dbus_message_iter_append_basic(&entry, DBUS_TYPE_STRING, &key);
    dbus_message_iter_open_container(&entry, DBUS_TYPE_VARIANT, "a(sa(us))", &variant);
    dbus_message_iter_open_container(&variant, DBUS_TYPE_ARRAY, "(sa(us))", &filters_arr);

    char *line = copy;
    while (line && *line) {
        char *nl = strchr(line, '\n');
        if (nl)
            *nl = '\0';

        char *bar = strchr(line, '|');
        if (bar) {
            *bar = '\0';
            char *label = trim_whitespace(line);
            char *specs = trim_whitespace(bar + 1);

            /* Strip trailing " (...)" from Windows filter label to avoid duplicate globs */
            char *paren = strstr(label, " (");
            if (paren && paren > label)
                *paren = '\0';
            if (!*label)
                label = "Files";

            if (*specs) {
                DBusMessageIter filter_struct, patterns_arr;
                dbus_message_iter_open_container(&filters_arr, DBUS_TYPE_STRUCT, NULL, &filter_struct);
                dbus_message_iter_append_basic(&filter_struct, DBUS_TYPE_STRING, &label);
                dbus_message_iter_open_container(&filter_struct, DBUS_TYPE_ARRAY, "(us)", &patterns_arr);

                char *tok = specs;
                while (tok && *tok) {
                    char *semi = strchr(tok, ';');
                    if (semi)
                        *semi = '\0';
                    char *pat = trim_whitespace(tok);
                    if (*pat) {
                        const char *glob = (strcmp(pat, "*.*") == 0) ? "*" : pat;
                        dbus_uint32_t kind = 0; /* 0 = glob pattern */
                        DBusMessageIter pat_struct;
                        dbus_message_iter_open_container(&patterns_arr, DBUS_TYPE_STRUCT, NULL, &pat_struct);
                        dbus_message_iter_append_basic(&pat_struct, DBUS_TYPE_UINT32, &kind);
                        dbus_message_iter_append_basic(&pat_struct, DBUS_TYPE_STRING, &glob);
                        dbus_message_iter_close_container(&patterns_arr, &pat_struct);
                    }
                    tok = semi ? semi + 1 : NULL;
                }

                dbus_message_iter_close_container(&filter_struct, &patterns_arr);
                dbus_message_iter_close_container(&filters_arr, &filter_struct);
            }
        }

        line = nl ? nl + 1 : NULL;
    }

    dbus_message_iter_close_container(&variant, &filters_arr);
    dbus_message_iter_close_container(&entry, &variant);
    dbus_message_iter_close_container(dict, &entry);
    free(copy);
}

static int hex_val(char c)
{
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
}

static void print_file_uri(const char *uri)
{
    if (!uri || strncmp(uri, "file://", 7) != 0)
        return;

    const char *p = uri + 7;
    if (strncmp(p, "localhost/", 10) == 0)
        p += 9;
    if (*p != '/')
        return;

    while (*p) {
        if (p[0] == '%' && p[1] && p[2]) {
            int hi = hex_val(p[1]);
            int lo = hex_val(p[2]);
            if (hi >= 0 && lo >= 0) {
                putchar((hi << 4) | lo);
                p += 3;
                continue;
            }
        }
        putchar((unsigned char)*p++);
    }
    putchar('\n');
}

static void handle_response_message(DBusMessage *msg)
{
    DBusMessageIter args;
    if (!dbus_message_iter_init(msg, &args))
        return;
    if (dbus_message_iter_get_arg_type(&args) != DBUS_TYPE_UINT32)
        return;

    dbus_uint32_t response_code = 1;
    dbus_message_iter_get_basic(&args, &response_code);
    if (response_code != 0)
        return;

    if (!dbus_message_iter_next(&args) || dbus_message_iter_get_arg_type(&args) != DBUS_TYPE_ARRAY)
        return;

    DBusMessageIter results;
    dbus_message_iter_recurse(&args, &results);
    while (dbus_message_iter_get_arg_type(&results) == DBUS_TYPE_DICT_ENTRY) {
        DBusMessageIter entry;
        dbus_message_iter_recurse(&results, &entry);
        if (dbus_message_iter_get_arg_type(&entry) == DBUS_TYPE_STRING) {
            const char *key = NULL;
            dbus_message_iter_get_basic(&entry, &key);
            if (key && strcmp(key, "uris") == 0 && dbus_message_iter_next(&entry) &&
                dbus_message_iter_get_arg_type(&entry) == DBUS_TYPE_VARIANT) {
                DBusMessageIter variant;
                dbus_message_iter_recurse(&entry, &variant);
                if (dbus_message_iter_get_arg_type(&variant) == DBUS_TYPE_ARRAY) {
                    DBusMessageIter uris;
                    dbus_message_iter_recurse(&variant, &uris);
                    while (dbus_message_iter_get_arg_type(&uris) == DBUS_TYPE_STRING) {
                        const char *uri = NULL;
                        dbus_message_iter_get_basic(&uris, &uri);
                        print_file_uri(uri);
                        dbus_message_iter_next(&uris);
                    }
                }
            }
        }
        dbus_message_iter_next(&results);
    }
}

int main(int argc, char **argv)
{
    const char *mode = (argc > 1 && argv[1][0]) ? argv[1] : "open";
    const char *title = (argc > 2 && argv[2][0]) ? argv[2] : "Open File";
    const char *start_dir = (argc > 3) ? argv[3] : "";
    const char *default_name = (argc > 4) ? argv[4] : "";
    const char *raw_filters = (argc > 5) ? argv[5] : "";

    int is_save = (strcmp(mode, "save") == 0);
    int is_folder = (strcmp(mode, "folder") == 0);
    int is_multi = (strcmp(mode, "open-multi") == 0);

    DBusError err;
    dbus_error_init(&err);

    DBusConnection *conn = dbus_bus_get(DBUS_BUS_SESSION, &err);
    if (!conn || dbus_error_is_set(&err)) {
        dbus_error_free(&err);
        return 2;
    }

    const char *match =
        "type='signal',sender='org.freedesktop.portal.Desktop',"
        "interface='org.freedesktop.portal.Request',member='Response'";
    dbus_bus_add_match(conn, match, &err);
    dbus_connection_flush(conn);
    if (dbus_error_is_set(&err)) {
        dbus_error_free(&err);
        return 2;
    }

    char token[64];
    snprintf(token, sizeof(token), "line_desktop_%ld_%u", (long)getpid(), (unsigned)time(NULL));

    DBusMessage *msg = dbus_message_new_method_call(
        "org.freedesktop.portal.Desktop",
        "/org/freedesktop/portal/desktop",
        "org.freedesktop.portal.FileChooser",
        is_save ? "SaveFile" : "OpenFile");
    if (!msg)
        return 2;

    const char *parent_window = "";
    DBusMessageIter args, options;
    dbus_message_iter_init_append(msg, &args);
    dbus_message_iter_append_basic(&args, DBUS_TYPE_STRING, &parent_window);
    dbus_message_iter_append_basic(&args, DBUS_TYPE_STRING, &title);
    dbus_message_iter_open_container(&args, DBUS_TYPE_ARRAY, "{sv}", &options);

    append_dict_string(&options, "handle_token", token);
    if (!is_save) {
        append_dict_bool(&options, "multiple", is_multi ? TRUE : FALSE);
        append_dict_bool(&options, "directory", is_folder ? TRUE : FALSE);
    } else if (default_name && default_name[0]) {
        append_dict_string(&options, "current_name", default_name);
    }

    if (start_dir && start_dir[0] == '/')
        append_dict_byte_array(&options, "current_folder", start_dir);

    if (!is_folder && raw_filters && raw_filters[0])
        append_dict_filters(&options, raw_filters);

    dbus_message_iter_close_container(&args, &options);

    DBusMessage *reply = dbus_connection_send_with_reply_and_block(conn, msg, 5000, &err);
    dbus_message_unref(msg);
    if (!reply || dbus_error_is_set(&err)) {
        dbus_error_free(&err);
        if (reply)
            dbus_message_unref(reply);
        return 2;
    }

    const char *handle_path = NULL;
    char expected_path[512];
    expected_path[0] = '\0';
    if (dbus_message_get_args(reply, &err, DBUS_TYPE_OBJECT_PATH, &handle_path, DBUS_TYPE_INVALID) &&
        handle_path && handle_path[0]) {
        snprintf(expected_path, sizeof(expected_path), "%s", handle_path);
    }
    dbus_error_free(&err);
    dbus_message_unref(reply);

    if (!expected_path[0])
        return 2;

    for (;;) {
        DBusMessage *incoming = dbus_connection_pop_message(conn);
        if (incoming) {
            if (dbus_message_is_signal(incoming, "org.freedesktop.portal.Request", "Response")) {
                const char *sig_path = dbus_message_get_path(incoming);
                if (sig_path && strcmp(sig_path, expected_path) == 0) {
                    handle_response_message(incoming);
                    dbus_message_unref(incoming);
                    fflush(stdout);
                    return 0;
                }
            }
            dbus_message_unref(incoming);
            continue;
        }

        if (!dbus_connection_get_is_connected(conn))
            return 2;

        dbus_connection_read_write(conn, 100);
    }
}
