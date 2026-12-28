/* Part of the library that the apps of a grid share, with the host, Swift and Foundation. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/random.h>
#include <unistd.h>

extern int __wrap_main(int, char **);

/* Swift's own copy of the thread's id, and where Foundation noted the program's path when the library was loaded. */
extern __thread pid_t swift_id __asm__("_ZZN5swift14threading_impl5linux13ulock_get_tidEvE3tid") __attribute__((visibility("hidden")));
extern const char *__CFProcessPath __attribute__((visibility("hidden")));
extern struct { unsigned long long seed[2]; _Bool deterministic; } _swift_stdlib_Hashing_parameters;

static int (*app_main)(int, char **);
static void (*app_start)(void);
static int (*app_settle)(int);
static const char *(*app_note)(int);

/* Batch.c calls the app's main by this name. */
int __real_main(int argc, char **argv) {
    if (!app_main) app_main = (int (*)(int, char **))dlsym(RTLD_DEFAULT, "main");
    return app_main(argc, argv);
}

/* An app with --responses brings its own versions of these. */
void swift_host_start(void) { if (app_start) app_start(); }
int swift_host_settle(int elapsed) { return app_settle ? app_settle(elapsed) : 0; }
const char *swift_host_note(int kind) { return app_note ? app_note(kind) : NULL; }

static void find(void *app) {
    void (*start)(void) = (void (*)(void))dlsym(app, "swift_host_start");
    if (!start || start == swift_host_start) return;
    app_start = start;
    app_settle = (int (*)(int))dlsym(app, "swift_host_settle");
    app_note = (const char *(*)(int))dlsym(app, "swift_host_note");
}

/* An app that is a program of its own is there before this library starts. RTLD_DEFAULT would find this library's own
   functions first, because it is linked with -Bsymbolic. */
__attribute__((constructor)) static void find_program(void) { find(dlopen(NULL, RTLD_LAZY)); }

/* Batch.c says why Swift's id changes and Dispatch's stays. */
void swift_host_forked(pid_t parent) {
    if (swift_id == parent) swift_id = getpid();
}

/* Loads this session's app and runs it. No Swift code has run in the launcher, so each session can still draw its own
   seed for the order of sets, as separate apps do. */
int swift_host_session(const char *path, int argc, char **argv) {
    swift_host_forked(getppid());
    if (!_swift_stdlib_Hashing_parameters.deterministic &&
        getrandom(_swift_stdlib_Hashing_parameters.seed, 16, 0) != 16) return 2;
    __CFProcessPath = path;
    void *app = dlopen(path, RTLD_LAZY | RTLD_GLOBAL);
    if (!app || !(app_main = (int (*)(int, char **))dlsym(app, "main"))) {
        fprintf(stderr, "%s\n", dlerror());
        return 3;
    }
    find(app);
    return __wrap_main(argc, argv);
}
