/* SPDX-License-Identifier: LGPL-2.1-or-later
 * Compiled and run only by registry-cache.sh in a throwaway Wine prefix. */
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0a00
#include <windows.h>
#include <stdio.h>
#include <string.h>

#define CHECK(expr) do { if (!(expr)) { fprintf(stderr, "line %d: %s\n", __LINE__, #expr); return 1; } } while (0)
#define TEST_KEY L"Software\\DJMAXRegistryCacheTest"

static int check_class(HKEY key)
{
    WCHAR name[64];
    DWORD len = sizeof(name) / sizeof(name[0]);
    return RegQueryInfoKeyW(key, name, &len, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL)
           == ERROR_SUCCESS && !wcscmp(name, L"InitialClass");
}

static int check_value(HKEY key, const WCHAR *path, DWORD expected)
{
    DWORD n = 0, size = sizeof(n);
    return RegGetValueW(key, path, L"data", RRF_RT_REG_DWORD, NULL, &n, &size) == ERROR_SUCCESS &&
           n == expected;
}

int main(int argc, char **argv)
{
    HKEY root, child, reopened;
    DWORD n = 123, changed = 456, disposition;
    char marker[32];
    const WCHAR *keep = L"old\\nested\\\xD14C\xC2A4\xD2B8";
    CHECK(argc == 2 && GetEnvironmentVariableA("DJMAX_TEMP_REGISTRY_TEST", marker, sizeof(marker)) == 1);
    CHECK(!strcmp(marker, "1"));

    if (!strcmp(argv[1], "seed"))
    {
        CHECK(!RegCreateKeyExW(HKEY_LOCAL_MACHINE, TEST_KEY, 0, NULL, 0, KEY_ALL_ACCESS, NULL, &root, &disposition));
        CHECK(disposition == REG_CREATED_NEW_KEY);
        CHECK(!RegSetKeyValueW(root, keep, L"data", REG_DWORD, &n, sizeof(n)));
        CHECK(!RegSetKeyValueW(root, L"edit", L"data", REG_DWORD, &n, sizeof(n)));
        CHECK(!RegSetKeyValueW(root, L"remove", L"data", REG_DWORD, &n, sizeof(n)));
        CHECK(!RegCreateKeyExW(root, L"classed", 0, L"InitialClass", 0, KEY_ALL_ACCESS, NULL, &child, NULL));
        CHECK(check_class(child));
        CHECK(!RegCloseKey(child));
        CHECK(!RegSetKeyValueW(HKEY_CURRENT_USER, TEST_KEY, L"data", REG_DWORD, &n, sizeof(n)));
    }
    else
    {
        CHECK(!RegOpenKeyExW(HKEY_LOCAL_MACHINE, TEST_KEY, 0, KEY_ALL_ACCESS, &root));
        if (!strcmp(argv[1], "edit"))
        {
            CHECK(check_value(root, keep, n));
            CHECK(!RegOpenKeyExW(root, L"classed", 0, KEY_READ, &child));
            CHECK(check_class(child));
            CHECK(!RegCloseKey(child));
            /* RegCreateKeyEx opens existing keys. Only a new key takes the supplied class. */
            CHECK(!RegCreateKeyExW(root, L"classed", 0, NULL, 0, KEY_ALL_ACCESS, NULL, &child, &disposition));
            CHECK(disposition == REG_OPENED_EXISTING_KEY && check_class(child));
            CHECK(!RegCloseKey(child));
            CHECK(!RegCreateKeyExW(root, L"classed", 0, L"Replacement", 0, KEY_ALL_ACCESS, NULL, &child, &disposition));
            CHECK(disposition == REG_OPENED_EXISTING_KEY && check_class(child));
            CHECK(!RegCreateKeyExW(child, L"", 0, L"Replacement", 0, KEY_READ, NULL, &reopened, NULL));
            CHECK(check_class(reopened));
            CHECK(!RegCloseKey(reopened));
            CHECK(!RegCloseKey(child));
            CHECK(!RegRenameKey(root, L"old", L"new"));
            CHECK(!RegSetKeyValueW(root, L"edit", L"data", REG_DWORD, &changed, sizeof(changed)));
            CHECK(!RegDeleteTreeW(root, L"remove"));
            CHECK(!RegSetKeyValueW(root, L"added", L"data", REG_DWORD, &n, sizeof(n)));
            CHECK(!RegCreateKeyExW(root, L"volatile", 0, NULL, REG_OPTION_VOLATILE, KEY_ALL_ACCESS, NULL, &child, NULL));
            CHECK(!RegCloseKey(child));
        }
        else
        {
            CHECK(!strcmp(argv[1], "verify"));
            CHECK(check_value(root, L"new\\nested\\\xD14C\xC2A4\xD2B8", n));
            CHECK(check_value(root, L"added", n));
            CHECK(check_value(root, L"edit", changed));
            CHECK(check_value(HKEY_CURRENT_USER, TEST_KEY, n));
            CHECK(!RegOpenKeyExW(root, L"classed", 0, KEY_READ, &child));
            CHECK(check_class(child));
            CHECK(!RegCloseKey(child));
            CHECK(RegOpenKeyExW(root, L"old", 0, KEY_READ, &child) == ERROR_FILE_NOT_FOUND);
            CHECK(RegOpenKeyExW(root, L"remove", 0, KEY_READ, &child) == ERROR_FILE_NOT_FOUND);
            CHECK(RegOpenKeyExW(root, L"volatile", 0, KEY_READ, &child) == ERROR_FILE_NOT_FOUND);
        }
    }
    CHECK(!RegCloseKey(root));
    return 0;
}
