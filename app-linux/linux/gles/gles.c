// A small libGLESv2.so.2 for a Linux that has none.
//
// Flutter opens libGLESv2.so.2 by name. Taking that library from another Linux does not work: it belongs to the
// libEGL, libGLX and libGLdispatch it was built with, and next to newer ones the window stays empty. This one holds no
// graphics code at all. It asks the libEGL of this PC where each function is and jumps there.
//
// names.inc (made by tool/package.sh from gl32.h) has one line G(glName) for each function.
#include <stddef.h>

void* old_dlopen(const char*, int);
void* old_dlsym(void*, const char*);
__asm__(".symver old_dlopen, dlopen@GLIBC_2.2.5");
__asm__(".symver old_dlsym, dlsym@GLIBC_2.2.5");

// what a function does that this PC does not have: nothing, and it answers 0
static long nothing(void) { return 0; }

#define G(n) __attribute__((visibility("hidden"))) void* p_##n = (void*)nothing;
#include "names.inc"
#undef G

// The arguments stay where they are, so one jump fits every function.
#define G(n) __asm__(".text\n.globl " #n "\n.type " #n ",@function\n" #n ":\n  jmp *p_" #n "(%rip)\n.size " #n ",.-" #n "\n");
#include "names.inc"
#undef G

__attribute__((constructor)) static void find(void) {
  void* egl = old_dlopen("libEGL.so.1", 0x102);  // RTLD_NOW | RTLD_GLOBAL
  if (!egl) return;
  void* (*ask)(const char*) = (void* (*)(const char*))old_dlsym(egl, "eglGetProcAddress");
  if (!ask) return;
  void* f;
#define G(n) if ((f = ask(#n))) p_##n = f;
#include "names.inc"
#undef G
}
