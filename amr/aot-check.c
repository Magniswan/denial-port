#include <dlfcn.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include "embedder.h"

static bool present(void *userdata, const void *pixels, size_t row_bytes, size_t height) {
  (void)userdata;
  (void)pixels;
  (void)row_bytes;
  (void)height;
  return true;
}

static void root_isolate(void *unused) {
  (void)unused;
  puts("DENIAL_AOT_ROOT_ISOLATE_READY");
  fflush(stdout);
  _Exit(0);
}

int main(int argc, char **argv) {
  if (argc != 5) return 2;
  void *library = dlopen(argv[1], RTLD_NOW | RTLD_GLOBAL);
  if (library == NULL) {
    fprintf(stderr, "%s\n", dlerror());
    return 3;
  }
  __typeof__(&FlutterEngineCreateAOTData) create = dlsym(library, "FlutterEngineCreateAOTData");
  __typeof__(&FlutterEngineRun) run = dlsym(library, "FlutterEngineRun");
  __typeof__(&FlutterEngineShutdown) shutdown = dlsym(library, "FlutterEngineShutdown");
  __typeof__(&FlutterEngineCollectAOTData) collect = dlsym(library, "FlutterEngineCollectAOTData");
  if (!create || !run || !shutdown || !collect) return 4;
  FlutterEngineAOTDataSource source = {.type = kFlutterEngineAOTDataSourceTypeElfPath, .elf_path = argv[2]};
  FlutterEngineAOTData data = NULL;
  if (create(&source, &data) != kSuccess) return 5;
  FlutterRendererConfig renderer = {.type = kSoftware};
  renderer.software.struct_size = sizeof(renderer.software);
  renderer.software.surface_present_callback = present;
  FlutterProjectArgs project = {
    .struct_size = sizeof(project),
    .assets_path = argv[3],
    .icu_data_path = argv[4],
    .aot_data = data,
    .shutdown_dart_vm_when_done = true,
    .root_isolate_create_callback = root_isolate,
  };
  FlutterEngine engine = NULL;
  FlutterEngineResult status = run(FLUTTER_ENGINE_VERSION, &renderer, &project, NULL, &engine);
  if (status != kSuccess) {
    fprintf(stderr, "FlutterEngineRun returned %d\n", status);
    return 6;
  }
  shutdown(engine);
  collect(data);
  return 7;
}
