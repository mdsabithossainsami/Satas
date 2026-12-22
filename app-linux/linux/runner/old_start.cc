// Lets a program built on a new Linux start on an old one.
//
// The only thing in this program that asks for a newer C library than the Flutter engine does is the ready-made start
// code (crt1.o), which wants __libc_start_main of glibc 2.34. This is the same start code with the version every
// 64-bit glibc has. Linked with -nostartfiles in place of crt1.o; crti.o, crtbegin.o, crtend.o and crtn.o stay.
#include <features.h>

#if defined(__x86_64__) && defined(__GLIBC__)

extern "C" {

int main(int, char**, char**);

typedef void (*start_fn)(int, char**, char**);
extern start_fn __preinit_array_start[] __attribute__((visibility("hidden")));
extern start_fn __preinit_array_end[] __attribute__((visibility("hidden")));
extern start_fn __init_array_start[] __attribute__((visibility("hidden")));
extern start_fn __init_array_end[] __attribute__((visibility("hidden")));
void _init(void) __attribute__((visibility("hidden")));

int old_libc_start_main(int (*)(int, char**, char**), int, char**,
                        void (*)(int, char**, char**), void (*)(void),
                        void (*)(void), void*);
__asm__(".symver old_libc_start_main, __libc_start_main@GLIBC_2.2.5");

static void run_init(int argc, char** argv, char** envp) {
  _init();
  for (start_fn* f = __init_array_start; f < __init_array_end; f++) (*f)(argc, argv, envp);
}
// Older glibc wants a function here; the arrays of "fini" are run by the loader (_dl_fini).
static void run_fini(void) {}

__attribute__((used, noreturn)) void old_start(long* sp, void (*rtld_fini)(void)) {
  old_libc_start_main(main, (int)*sp, (char**)(sp + 1), run_init, run_fini, rtld_fini, sp);
  __builtin_trap();
}

__asm__(
    ".text\n.globl _start\n.type _start,@function\n_start:\n"
    ".cfi_startproc\n.cfi_undefined rip\n"
    "  endbr64\n"
    "  xor %ebp, %ebp\n"
    "  mov %rsp, %rdi\n"
    "  mov %rdx, %rsi\n"
    "  and $-16, %rsp\n"
    "  call old_start\n"
    "  hlt\n"
    ".cfi_endproc\n.size _start, .-_start\n");
}

#endif
