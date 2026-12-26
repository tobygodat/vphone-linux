#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/wait.h>
#include <termios.h>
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
        execl("/market", "market", NULL);
        fail("exec");
    }
    int status;
    if (waitpid(child, &status, 0) != child)
        fail("wait");
    if (!WIFEXITED(status) || WEXITSTATUS(status)) {
        fprintf(stderr, "market status %d\n", status);
        exit(1);
    }
    FILE *trace = fopen("trace.json", "r");
    if (!trace || unlink("trace.json"))
        fail("trace");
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
    struct termios tty;
    if (tcgetattr(0, &tty))
        fail("console");
    cfmakeraw(&tty);
    if (tcsetattr(0, TCSANOW, &tty) || mount("proc", "/proc", "proc", 0, ""))
        fail("init");
    puts("READY");
    fflush(stdout);
    char steps[4096];
    unsigned sequence = 0;
    while (fgets(steps, sizeof(steps), stdin) && strchr(steps, '\n'))
        replay(steps, ++sequence);
    return 1;
}
