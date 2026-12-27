#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/wait.h>
#include <unistd.h>

static void fail(const char *what)
{
    perror(what);
    exit(1);
}

static void replay(const char *steps, unsigned sequence)
{
    FILE *input = fopen("steps.json", "w");
    if (!input || fputs(steps, input) == EOF || fclose(input))
        fail("steps");
    pid_t child = fork();
    if (child < 0)
        fail("fork");
    if (!child) {
        if (!freopen("steps.json", "r", stdin))
            fail("stdin");
        if (!freopen("app.log", "w", stdout) || dup2(STDOUT_FILENO, STDERR_FILENO) < 0)
            fail("log");
        execl("/app", "app", NULL);
        fail("exec");
    }
    int status;
    if (waitpid(child, &status, 0) != child)
        fail("wait");
    int code = WIFEXITED(status) ? WEXITSTATUS(status) : -WTERMSIG(status);
    FILE *trace = fopen("trace.json", "r");
    if (trace && unlink("trace.json"))
        fail("trace");
    if (code || !trace) {
        if (trace)
            fclose(trace);
        printf("TRACE %u %d\n", sequence, code);
        fflush(stdout);
        return;
    }
    printf("TRACE %u\n", sequence);
    char block[4096];
    size_t n;
    while ((n = fread(block, 1, sizeof(block), trace)))
        if (fwrite(block, 1, n, stdout) != n)
            fail("write");
    if (ferror(trace) || fclose(trace) || putchar('\n') == EOF || fflush(stdout))
        fail("trace output");
}

int main(void)
{
    if (mount("proc", "/proc", "proc", 0, "") || mount("devtmpfs", "/dev", "devtmpfs", 0, ""))
        fail("init");
    int port;
    for (unsigned attempt = 0; (port = open("/dev/vport0p1", O_RDWR)) < 0; ++attempt) {
        if (errno != ENOENT || attempt == 300)
            fail("open virtio port");
        usleep(10000);
    }
    if (umount2("/dev", MNT_DETACH) || dup2(port, STDIN_FILENO) < 0 || dup2(port, STDOUT_FILENO) < 0)
        fail("virtio port");
    if (port > STDOUT_FILENO)
        close(port);
    puts("READY");
    fflush(stdout);
    char steps[32768 + 2];
    unsigned sequence = 0;
    while (fgets(steps, sizeof(steps), stdin) && strchr(steps, '\n'))
        replay(steps, ++sequence);
    return 1;
}
