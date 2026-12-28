/* The launcher of all apps that share a library. LivePool.c forks the sessions before main, so only they get here. */
#include <limits.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <unistd.h>

extern int swift_host_session(const char *, int, char **);

/* LivePool.c renews the id in the Swift that a packed app contains. This program has none, and the library renews its own. */
__thread pid_t swift_id __asm__("_ZZN5swift14threading_impl5linux13ulock_get_tidEvE3tid");

int main(int argc, char **argv) {
    static char path[PATH_MAX];
    /* Without arguments, this only shows that the library can be loaded. */
    if (argc == 1) return 0;
    if (argc != 5 || strcmp(argv[1], "--swift-host-live") || !realpath("app", path) || unlink("app")) return 2;
    return swift_host_session(path, argc, argv);
}
