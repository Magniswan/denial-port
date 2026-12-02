#include <dlfcn.h>
#include <stdbool.h>
#include <stdio.h>

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    void *engine = dlopen(argv[1], RTLD_LOCAL | RTLD_NOW);
    if (!engine) {
        fprintf(stderr, "%s\n", dlerror());
        return 1;
    }
    bool (*runs_aot)(void) = (bool (*)(void))dlsym(engine, "FlutterEngineRunsAOTCompiledDartCode");
    void *proc_addresses = dlsym(engine, "FlutterEngineGetProcAddresses");
    if (!runs_aot || !proc_addresses || !runs_aot()) {
        fputs("Denial Flutter AOT ABI probe failed\n", stderr);
        return 1;
    }
    puts("Official Denial Flutter engine loaded; AOT mode confirmed");
    dlclose(engine);
    return 0;
}
