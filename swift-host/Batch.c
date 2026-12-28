#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <link.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdio_ext.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/prctl.h>
#include <sys/single_threaded.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern int __real_main(int, char **);
extern void swift_host_load_codecs(void);

/* LivePool.c adds these to packed apps, for --compact. */
extern __attribute__((weak)) void swift_host_pool(char **);
__attribute__((weak)) void swift_host_idle(void) {}

/* support/Responses.swift replaces these in apps that use --responses. */
__attribute__((weak)) void swift_host_start(void) {}
__attribute__((weak)) int swift_host_settle(int elapsed) { (void)elapsed; return 0; }
__attribute__((weak)) const char *swift_host_note(int kind) { (void)kind; return NULL; }

/* Part of every app through Swift's concurrency runtime. */
extern __attribute__((weak)) int _dispatch_get_main_queue_handle_4CF(void);
extern __attribute__((weak)) void _dispatch_main_queue_callback_4CF(void *);

/* A sum over how often each other thread has slept and woken, or -1 while one of them can run. Two equal
   results in a row mean that no thread ran in between. */
static long long others(void) {
    DIR *tasks = opendir("/proc/self/task");
    if (!tasks) return 0;
    long long sum = 0;
    struct dirent *entry;
    while (sum >= 0 && (entry = readdir(tasks))) {
        if (!isdigit((unsigned char)entry->d_name[0]) || atoi(entry->d_name) == getpid()) continue;
        char path[64], text[4096];
        snprintf(path, sizeof path, "/proc/self/task/%.20s/status", entry->d_name);
        int file = open(path, O_RDONLY | O_CLOEXEC);
        ssize_t size = file < 0 ? 0 : read(file, text, sizeof text - 1);
        if (file >= 0) close(file);
        if (size <= 0) { sum = -1; break; }
        text[size] = 0;
        char *line = strstr(text, "voluntary_ctxt_switches:");
        sum = strstr(text, "State:\tS") && line ? sum + atoi(entry->d_name) + atoll(line + 24) : -1;
    }
    closedir(tasks);
    return sum;
}

/* Runs the main queue until it is empty and every other thread sleeps, for up to two seconds.
   Returns whether anything ran. */
int swift_host_rest(void) {
    static long long before;
    if (!_dispatch_get_main_queue_handle_4CF || !_dispatch_main_queue_callback_4CF) return 0;
    int changed = 0;
    for (int spare = 40000; spare > 0; spare--) {
        long long first = others();
        struct pollfd queue = {_dispatch_get_main_queue_handle_4CF(), POLLIN, 0};
        if (poll(&queue, 1, 0) > 0) {
            unsigned long long count;
            if (read(queue.fd, &count, sizeof count) < 0) {}
            _dispatch_main_queue_callback_4CF(NULL);
            changed = 1;
            continue;
        }
        if (first >= 0 && first == others()) {
            changed |= first != before;
            before = first;
            return changed;
        }
        changed = 1;
        usleep(50);
    }
    return changed;
}

static int renew(struct dl_phdr_info *library, size_t size, void *parent) {
    const char *name = strrchr(library->dlpi_name, '/');
    if (!name || !library->dlpi_tls_data) return 0;
    if (strcmp(name, "/libswiftCore.so") && strcmp(name, "/libswift_Concurrency.so")) return 0;
    for (int i = 0; i < library->dlpi_phnum; i++) {
        if (library->dlpi_phdr[i].p_type != PT_TLS) continue;
        for (size_t at = 0; at + sizeof(pid_t) <= library->dlpi_phdr[i].p_memsz; at += sizeof(pid_t)) {
            pid_t *id = (pid_t *)((char *)library->dlpi_tls_data + at);
            if (*id == *(pid_t *)parent) *id = getpid();
        }
    }
    return 0;
}

/* Swift keeps a thread's id for its locks and doesn't renew it after a fork. With the parent's id, two threads that
   want the same lock can wait for each other forever. Dispatch must keep the parent's id: it has already recorded it
   as the main queue's owner, and stops the app if the two differ. LivePool.c replaces this in packed apps. */
__attribute__((weak)) void swift_host_forked(pid_t parent) { dl_iterate_phdr(renew, &parent); }

/* Part of an app only if it uses Foundation's run loop, for example through a Timer. */
extern __attribute__((weak)) int CFRunLoopRunInMode(const void *, double, unsigned char);
extern __attribute__((weak)) const void *const kCFRunLoopDefaultMode;

/* Runs one turn of the main loop, waiting up to `seconds` for something to do. */
void swift_host_turn(double seconds) {
    if (CFRunLoopRunInMode && &kCFRunLoopDefaultMode) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, seconds, 1);
        return;
    }
    if (seconds < 0) seconds = 0;
    struct timespec wait = {(time_t)seconds, (long)((seconds - (time_t)seconds) * 1e9)};
    if (!_dispatch_get_main_queue_handle_4CF || !_dispatch_main_queue_callback_4CF) {
        nanosleep(&wait, NULL);
        return;
    }
    struct pollfd queue = {_dispatch_get_main_queue_handle_4CF(), POLLIN, 0};
    if (ppoll(&queue, 1, &wait, NULL) <= 0) return;
    unsigned long long count;
    if (read(queue.fd, &count, sizeof count) < 0) {}
    _dispatch_main_queue_callback_4CF(NULL);
}

static void fail(const char *what) {
    perror(what);
    _exit(2);
}

static long long now(void) {
    struct timespec t;
    if (clock_gettime(CLOCK_MONOTONIC, &t)) fail("clock");
    return t.tv_sec * 1000000000LL + t.tv_nsec;
}

static void prepare(int index, const char *steps, size_t size) {
    char directory[32];
    snprintf(directory, sizeof directory, "%04d", index);
    if (setsid() < 0 || mkdir(directory, 0777) || chdir(directory)) fail("scenario");
    char *path = getcwd(NULL, 0);
    if (!path || setenv("HOME", path, 1) || setenv("TMPDIR", path, 1) ||
        setenv("XDG_CACHE_HOME", path, 1)) fail("environment");
    free(path);
    if (!freopen("app.log", "w", stdout) || dup2(1, 2) < 0) fail("app.log");
    int input = memfd_create("steps", MFD_CLOEXEC);
    __fpurge(stdin);
    clearerr(stdin);
    if (input < 0 || write(input, steps, size) != (ssize_t)size ||
        lseek(input, 0, SEEK_SET) < 0 || dup2(input, 0) < 0) fail("steps");
    close(input);
}

int __wrap_main(int argc, char **argv) {
    if (argc == 5 && !strcmp(argv[1], "--swift-host-fork") && swift_host_pool) swift_host_pool(argv);
    if (argc == 5 && !strcmp(argv[1], "--swift-host-live")) {
        if (prctl(PR_SET_PDEATHSIG, SIGKILL) || getppid() != atoi(argv[4])) _exit(2);
        if (fcntl(atoi(argv[2]), F_SETFD, FD_CLOEXEC) ||
            fcntl(atoi(argv[3]), F_SETFD, FD_CLOEXEC)) fail("live pipes");
        return __real_main(argc, argv);
    }
    if (argc != 5 || strcmp(argv[1], "--swift-host-batch")) return __real_main(argc, argv);
    if (atoi(argv[4])) unsetenv("LD_BIND_NOW");
    swift_host_load_codecs();
    if (!__libc_single_threaded) return 75;
    int jobs = atoi(argv[2]);
    long timeout = atol(argv[3]);
    if (jobs < 1 || jobs > 64 || timeout < 1 || timeout > INT_MAX) return 2;
    argv[1] = NULL;
    sigset_t child, saved;
    sigemptyset(&child);
    sigaddset(&child, SIGCHLD);
    if (sigprocmask(SIG_BLOCK, &child, &saved)) fail("sigprocmask");
    struct worker {
        pid_t pid;
        int index;
        long long deadline;
    } active[64];
    int count = 0, index = 0;
    char *steps = NULL;
    size_t capacity = 0;
    pid_t parent = getpid();
    for (;;) {
        while (count < jobs) {
            ssize_t size = getline(&steps, &capacity, stdin);
            if (size < 0) {
                if (ferror(stdin)) fail("read batch");
                break;
            }
            ++index;
            pid_t pid = fork();
            if (pid < 0) fail("fork");
            if (pid == 0) {
                if (prctl(PR_SET_PDEATHSIG, SIGKILL) || getppid() != parent) _exit(2);
                if (sigprocmask(SIG_SETMASK, &saved, NULL)) fail("sigprocmask");
                swift_host_forked(parent);
                prepare(index, steps, size - 1);
                free(steps);
                return __real_main(1, argv);
            }
            active[count++] = (struct worker){pid, index, now() + timeout * 1000000000LL};
        }
        if (!count) break;
        long long deadline = LLONG_MAX;
        for (int i = count - 1; i >= 0; --i) {
            struct worker w = active[i];
            int status;
            pid_t done = waitpid(w.pid, &status, WNOHANG);
            if (done < 0) fail("waitpid");
            if (!done && now() < w.deadline) {
                if (w.deadline < deadline) deadline = w.deadline;
                continue;
            }
            if (!done) {
                kill(-w.pid, SIGKILL);
                kill(w.pid, SIGKILL);
                if (waitpid(w.pid, &status, 0) < 0) fail("waitpid");
            }
            printf("%d %d %d %d\n", w.index, w.pid,
                   WIFEXITED(status) ? WEXITSTATUS(status) : -WTERMSIG(status), !done);
            fflush(stdout);
            active[i] = active[--count];
        }
        if (count && (count == jobs || feof(stdin))) {
            long long left = deadline - now();
            if (left <= 0) continue;
            struct timespec wait = {left / 1000000000, left % 1000000000};
            if (sigtimedwait(&child, NULL, &wait) < 0 && errno != EAGAIN && errno != EINTR)
                fail("sigtimedwait");
        }
    }
    free(steps);
    return 0;
}
