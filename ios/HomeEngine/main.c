// Fixed, offline worker. Never accept a program, a search path or a scan path
// from a client. The parent gives us a verified capture.zip in a private cwd.
#include <dlfcn.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <wchar.h>

int main(int argc, char **argv) {
    if (argc != 1 || access("capture.zip", R_OK) != 0) return 64;
    uint32_t size = PATH_MAX;
    char path[PATH_MAX], exe[PATH_MAX], library[PATH_MAX], modules[PATH_MAX];
    if (_NSGetExecutablePath(path, &size) || !realpath(path, exe)) return 70;
    char *helper = strrchr(exe, '/');
    if (!helper) return 70;
    *helper = '\0';
    char *contents = strrchr(exe, '/');
    if (!contents || strcmp(contents, "/Helpers") != 0) return 70;
    *contents = '\0';
    // CPython interprets a colon in Py_SetPath as a path separator.
    if (strchr(exe, ':') || snprintf(library, sizeof library,
        "%s/Frameworks/HomeEngine.framework/Versions/A/HomeEngine", exe) >= PATH_MAX ||
        snprintf(modules, sizeof modules, "%s/Frameworks/HomeEngine.framework/Versions/A/Resources/runtime.zip", exe) >= PATH_MAX)
        return 70;
    void *lib = dlopen(library, RTLD_NOW | RTLD_GLOBAL);
    if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 70; }
    wchar_t *(*decode)(const char *, size_t *) = dlsym(lib, "Py_DecodeLocale");
    void (*setPath)(const wchar_t *) = dlsym(lib, "Py_SetPath");
    int (*run)(int, char **) = dlsym(lib, "Py_BytesMain");
    if (!decode || !setPath || !run) return 70;
    wchar_t *isolated = decode(modules, NULL);
    if (!isolated) return 70;
    setPath(isolated);
    char *args[] = {argv[0], "-I", "-B", "-S", "-c", "import home_bootstrap", NULL};
    return run(6, args);
}
