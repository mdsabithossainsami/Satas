#include <dlfcn.h>
#include <limits.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#include <string>

#include "my_application.h"

#if defined(__x86_64__) && defined(__GLIBC__)
// The names these have in every 64-bit glibc, not only in the newest (see old_start.cc).
__asm__(".symver dlopen, dlopen@GLIBC_2.2.5");
__asm__(".symver dlerror, dlerror@GLIBC_2.2.5");
#endif

// The background modes belong to the small program that stands beside this one.
static bool is_background(const char* arg) {
  return strcmp(arg, "--tracker") == 0 || strcmp(arg, "--record") == 0;
}

int main(int argc, char** argv) {
  char self[PATH_MAX];
  ssize_t n = readlink("/proc/self/exe", self, sizeof(self) - 1);
  std::string dir = n > 0 ? std::string(self, n) : std::string(argv[0]);
  dir.erase(dir.find_last_of('/') == std::string::npos ? 0
                                                       : dir.find_last_of('/'));
  // Only looks whether every library is there (the starter of the AppImage asks this).
  if (argc == 2 && strcmp(argv[1], "--version") == 0) {
    // GTK opens these two later, by name, and ends the program when they are not there.
    for (const char* name : {"libEGL.so.1", "libGLESv2.so.2"}) {
      if (dlopen(name, RTLD_LAZY) == nullptr) {
        fprintf(stderr, "%s\n", dlerror());
        return 3;
      }
    }
    puts("Satas " SATAS_VERSION);
    return 0;
  }
  for (int i = 1; i < argc; i++) {
    if (is_background(argv[i])) {
      std::string recorder = dir + "/satas-recorder";
      execv(recorder.c_str(), argv);
      return 1;  // no recorder here: never open a window in the background
    }
  }
  // The spare libraries of the AppImage are for this program only, not for the ones it opens. The loader has read
  // the path already, so taking it away here changes nothing for this program.
  if (const char* old = getenv("SATAS_OLD_LIBS")) {
    if (*old != '\0') {
      setenv("LD_LIBRARY_PATH", old, 1);
    } else {
      unsetenv("LD_LIBRARY_PATH");
    }
    unsetenv("SATAS_OLD_LIBS");
  }
  g_autoptr(MyApplication) app = my_application_new();
  return g_application_run(G_APPLICATION(app), argc, argv);
}
