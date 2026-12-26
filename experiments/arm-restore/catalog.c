#define _GNU_SOURCE
#include <inttypes.h>
#include <linux/mempolicy.h>
#include <poll.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/syscall.h>
#include <termios.h>
#include <unistd.h>

enum { ITEMS = 1 << 23, LINES = 8192 };
struct item {
    uint32_t cents;
    uint16_t stock;
    uint16_t department;
};
_Alignas(4096) static struct item catalog[ITEMS];

static void fail(const char *name)
{
    perror(name);
    exit(1);
}

static volatile uint32_t *mailbox(unsigned node)
{
    unsigned long mask = 1UL << node;
    long page = sysconf(_SC_PAGESIZE);
    void *ptr = mmap(NULL, page, PROT_READ | PROT_WRITE,
                     MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (ptr == MAP_FAILED ||
        syscall(SYS_mbind, ptr, page, MPOL_BIND, &mask, 8 * sizeof(mask), 0) ||
        mlock(ptr, page))
        fail("bind mailbox");
    return ptr;
}

static uint64_t address(volatile uint32_t *word)
{
    long page = sysconf(_SC_PAGESIZE);
    FILE *map = fopen("/proc/self/pagemap", "r");
    uint64_t pte;
    if (!map || fseek(map, (uintptr_t)word / page * 8, SEEK_SET) ||
        fread(&pte, sizeof(pte), 1, map) != 1 || !(pte >> 63))
        fail("pagemap");
    fclose(map);
    return (pte & ((1ULL << 55) - 1)) * page;
}

static uint64_t query(char op, uint32_t seed)
{
    uint64_t sum = 0;
    if (op == 's') {
        for (unsigned i = 0; i < ITEMS; i++) {
            struct item row = catalog[i];
            if (row.department == (seed & 31) && row.stock < (seed % 2048))
                sum += row.cents * (uint64_t)row.stock;
        }
    } else {
        for (unsigned i = 0; i < LINES; i++) {
            seed = 1664525 * seed + 1013904223;
            struct item row = catalog[seed % ITEMS];
            unsigned qty = 1 + (seed >> 29);
            if (row.stock >= qty)
                sum += qty * row.cents;
        }
    }
    return sum;
}

static void touch_pages(uint32_t seed)
{
    unsigned touched = 0;
    for (unsigned i = 0; i < ITEMS; i += 4096 / sizeof(struct item)) {
        volatile uint32_t *price = &catalog[i].cents;
        uint32_t old = *price;
        *price = old ^ seed;
        if (*price != (old ^ seed))
            exit(1);
        *price = old;
        ++touched;
    }
    printf("TOUCHED %u\n", touched);
}

int main(void)
{
    struct termios tty;
    if (tcgetattr(0, &tty))
        fail("console");
    cfmakeraw(&tty);
    if (tcsetattr(0, TCSANOW, &tty) || mount("proc", "/proc", "proc", 0, ""))
        fail("init");
    setbuf(stdout, NULL);
    volatile uint32_t *local = mailbox(0), *window = mailbox(1);
    for (unsigned i = 0; i < ITEMS; i++) {
        unsigned key = (i * 2654435761u + 321) % ITEMS;
        catalog[i] = (struct item){100 + (key >> 5) + (key & 31), 1 + (key >> 12), key & 31};
    }
    printf("READY %" PRIu64 " %" PRIu64 "\n", address(local), address(window));
    char line[64], op;
    uint32_t seed, sequence = 0;
    while (fgets(line, sizeof(line), stdin)) {
        if (sscanf(line, "%c %u", &op, &seed) != 2)
            return 1;
        if (op == 'd')
            touch_pages(seed);
        if (op == 'c' || op == 's' || op == 'f' || op == 'd') {
            uint64_t sum = query(op, seed) + (op == 'f');
            uint32_t last = *local, reply = *window;
            *local = *window = seed;
            printf("TOTAL %u %u %u %u %" PRIu64 "\n", ++sequence, seed, last, reply, sum);
        } else if (op == 'b') {
            struct pollfd input = { .fd = 0, .events = POLLIN };
            uint64_t sum = 0;
            unsigned count = 0;
            do {
                sum += query('c', seed + (count++ % 2));
                if (count == 2)
                    puts("BUSY");
            } while (count < 2 || poll(&input, 1, 0) == 0);
            if (!fgets(line, sizeof(line), stdin) || strcmp(line, "end\n"))
                return 1;
            printf("DONE %u %" PRIu64 " %u %u\n", count, sum, *local, *window);
        } else {
            return 1;
        }
    }
    return 1;
}
