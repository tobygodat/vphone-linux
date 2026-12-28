#define _GNU_SOURCE
#include <fcntl.h>
#include <malloc.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/single_threaded.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

enum { SESSIONS = 1024 };

extern void swift_host_load_codecs(void);
extern void swift_host_warm(void);

static int pooled;

/* The ids that Swift and Dispatch keep for their locks. Packed apps contain both libraries. */
extern __thread pid_t swift_id __asm__("_ZZN5swift14threading_impl5linux13ulock_get_tidEvE3tid") __attribute__((visibility("hidden")));
extern __thread pid_t dispatch_id __asm__("__dispatch_tsd") __attribute__((visibility("hidden")));

void swift_host_forked(pid_t parent) {
    if (swift_id == parent) swift_id = getpid();
    if (dispatch_id == parent) dispatch_id = getpid();
}

static void follow(pid_t parent) {
    if (prctl(PR_SET_PDEATHSIG, SIGKILL) || getppid() != parent) _exit(2);
}

static void prepare(int *fds, pid_t parent, char **argv) {
    if (setsid() < 0 || fchdir(fds[2])) _exit(2);
    if (getenv("VPHONE_LOG")) {
        int log = open("app.log", O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0600);
        if (log < 0 || dup2(log, 2) < 0 || unsetenv("VPHONE_LOG")) _exit(2);
        close(log);
    }
    close(fds[2]);
    char *path = getcwd(NULL, 0);
    if (!path || setenv("HOME", path, 1) || setenv("TMPDIR", path, 1) ||
        setenv("XDG_CACHE_HOME", path, 1)) _exit(2);
    free(path);
    memcpy(argv[1], "--swift-host-live", sizeof "--swift-host-live");
    snprintf(argv[2], 11, "%010d", fds[0]);
    snprintf(argv[3], 11, "%010d", fds[1]);
    snprintf(argv[4], 11, "%010d", parent);
}

/* Gives back what only the last screen needed: free heap pages, and stack below this call. Inlined into a function
   with a larger frame, it would clear that function's own stack. */
__attribute__((noinline)) void swift_host_idle(void) {
    if (!pooled) return;
    malloc_trim(0);
    uintptr_t end = ((uintptr_t)__builtin_frame_address(0) - 4096) & -4096ul;
    madvise((void *)(end - (1 << 20)), 1 << 20, MADV_DONTNEED);
}

/* Forks a session for each request and returns only in the sessions, which go on as live apps. Swift, Foundation
   and the host are loaded by then, so sessions share those pages. Nothing of the app has run. */
void swift_host_pool(char **argv) {
    if (strlen(argv[2]) != 10 || strlen(argv[3]) != 10 || strlen(argv[4]) != 10) _exit(2);
    follow(atoi(argv[4]));
    swift_host_load_codecs();
    swift_host_warm();
    pooled = 1;
    swift_host_idle();
    mallopt(M_TRIM_THRESHOLD, 64 << 20);
    if (atoi(argv[3])) unsetenv("LD_BIND_NOW");
    if (!__libc_single_threaded || signal(SIGCHLD, SIG_DFL) == SIG_ERR) _exit(2);
    int control = atoi(argv[2]);
    pid_t parent = getpid(), children[SESSIONS] = {0};
    for (;;) {
        int request, result, fds[3];
        struct iovec io = {&request, sizeof request};
        union { struct cmsghdr header; char data[CMSG_SPACE(sizeof fds)]; } rights;
        struct msghdr msg = {.msg_iov = &io, .msg_iovlen = 1,
                             .msg_control = &rights, .msg_controllen = sizeof rights};
        ssize_t size = recvmsg(control, &msg, MSG_CMSG_CLOEXEC);
        if (!size) _exit(0);
        if (size != sizeof request || msg.msg_flags & (MSG_TRUNC | MSG_CTRUNC) ||
            !request || request < -SESSIONS || request > SESSIONS) _exit(2);
        pid_t *child = &children[abs(request) - 1];
        if (request < 0) {
            struct cmsghdr *h = CMSG_FIRSTHDR(&msg);
            if (*child || !h || h->cmsg_level != SOL_SOCKET || h->cmsg_type != SCM_RIGHTS ||
                h->cmsg_len != CMSG_LEN(sizeof fds) || !__libc_single_threaded) _exit(2);
            memcpy(fds, CMSG_DATA(h), sizeof fds);
            *child = fork();
            if (*child < 0) _exit(2);
            if (!*child) {
                swift_host_forked(parent);
                follow(parent);
                close(control);
                prepare(fds, parent, argv);
                return;
            }
            for (int i = 0; i < 3; ++i) close(fds[i]);
            result = *child;
        } else {
            if (!*child) _exit(2);
            kill(-*child, SIGKILL);
            kill(*child, SIGKILL);
            if (waitpid(*child, &result, 0) != *child) _exit(2);
            *child = 0;
        }
        if (write(control, &result, sizeof result) != sizeof result) _exit(2);
    }
}
