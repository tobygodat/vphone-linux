#define _POSIX_C_SOURCE 200809L
#include <err.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>
#include <unicorn/unicorn.h>

#define TEXT_BASE UINT64_C(0x100000000)
#define STACK_TOP UINT64_C(0x200000000)
#define STACK_SIZE 65536
#define IMAGE_LIMIT (16 << 20)
#define CARRY (1u << 29)

enum {
    LC_SYMTAB = 2, LC_DYSYMTAB = 0xb, LC_LOAD_DYLINKER = 0xe,
    LC_SEGMENT_64 = 0x19, LC_UUID = 0x1b, LC_DYLD_INFO_ONLY = 0x80000022,
    LC_FUNCTION_STARTS = 0x26, LC_MAIN = 0x80000028, LC_DATA_IN_CODE = 0x29,
    LC_ENCRYPTION_INFO_64 = 0x2c, LC_BUILD_VERSION = 0x32
};

static void check(uc_err result) {
    if (result != UC_ERR_OK)
        errx(125, "%s", uc_strerror(result));
}

static void require(int condition) {
    if (!condition)
        errx(125, "expected a freestanding arm64 iOS test executable");
}

static uint32_t u32(const uint8_t *p) {
    uint32_t v;
    memcpy(&v, p, sizeof v);
    return v;
}

static uint64_t u64(const uint8_t *p) {
    uint64_t v;
    memcpy(&v, p, sizeof v);
    return v;
}

static uint64_t load(uc_engine *uc, const char *path) {
    FILE *f = fopen(path, "rb");
    if (!f)
        err(125, "%s", path);
    require(fseek(f, 0, SEEK_END) == 0);
    long length = ftell(f);
    require(length >= 32 && length <= IMAGE_LIMIT);
    rewind(f);
    size_t size = length;
    uint8_t *image = malloc(size);
    require(image && fread(image, 1, size, f) == size);
    fclose(f);

    require(u32(image) == 0xfeedfacf && u32(image + 4) == 0x0100000c &&
            u32(image + 8) == 0 && u32(image + 12) == 2);
    uint32_t count = u32(image + 16);
    size_t offset = 32, end = offset + u32(image + 20);
    require(end <= size);
    uint64_t text = 0, entry = 0;
    int ios = 0;
    for (uint32_t i = 0; i < count; i++) {
        require(end - offset >= 8);
        const uint8_t *cmd = image + offset;
        uint32_t n = u32(cmd + 4);
        require(n >= 8 && n % 8 == 0 && n <= end - offset);
        offset += n;
        switch (u32(cmd)) {
        case LC_SEGMENT_64:
            require(n >= 72);
            const char *name = (const char *)cmd + 8;
            uint64_t fileoff = u64(cmd + 40), filesize = u64(cmd + 48);
            require(fileoff <= size && filesize <= size - fileoff);
            if (!strncmp(name, "__TEXT", 16)) {
                require(!text && u64(cmd + 24) == TEXT_BASE && fileoff == 0 &&
                        filesize >= end && filesize == u64(cmd + 32) &&
                        filesize % 16384 == 0 && u32(cmd + 60) == 5);
                text = filesize;
            } else {
                require(!strncmp(name, "__PAGEZERO", 16) || !strncmp(name, "__LINKEDIT", 16));
            }
            break;
        case LC_MAIN:
            require(n == 24 && !entry);
            entry = u64(cmd + 8);
            require(entry >= end && entry % 4 == 0);
            break;
        case LC_BUILD_VERSION:
            require(n >= 24 && u32(cmd + 8) == 2);
            ios = 1;
            break;
        case LC_DYLD_INFO_ONLY:
            require(n == 48 && !u32(cmd + 12) && !u32(cmd + 20) &&
                    !u32(cmd + 28) && !u32(cmd + 36));
            break;
        case LC_ENCRYPTION_INFO_64:
            require(n == 24 && !u32(cmd + 16));
            break;
        case LC_SYMTAB: case LC_DYSYMTAB: case LC_LOAD_DYLINKER:
        case LC_UUID: case LC_FUNCTION_STARTS: case LC_DATA_IN_CODE:
            break;
        default:
            errx(125, "unsupported load command %#x", u32(cmd));
        }
    }
    require(ios && offset == end && entry && entry < text);
    check(uc_mem_map(uc, TEXT_BASE, text, UC_PROT_READ | UC_PROT_EXEC));
    check(uc_mem_write(uc, TEXT_BASE, image, text));
    free(image);
    check(uc_mem_map(uc, STACK_TOP - STACK_SIZE, STACK_SIZE, UC_PROT_READ | UC_PROT_WRITE));
    uint64_t sp = STACK_TOP;
    check(uc_reg_write(uc, UC_ARM64_REG_SP, &sp));
    return TEXT_BASE + entry;
}

static uint64_t reg(uc_engine *uc, int id) {
    uint64_t value = 0;
    check(uc_reg_read(uc, id, &value));
    return value;
}

static int on_stack(uint64_t addr, size_t n) {
    return addr >= STACK_TOP - STACK_SIZE && addr <= STACK_TOP - n;
}

static void syscall_hook(uc_engine *uc, uint32_t exception, void *status) {
    uint32_t op;
    check(uc_mem_read(uc, reg(uc, UC_ARM64_REG_PC) - 4, &op, sizeof op));
    if (exception != 2 || op != 0xd4001001)
        errx(125, "expected svc #0x80");
    int32_t call = (int32_t)reg(uc, UC_ARM64_REG_X16);
    uint64_t x0 = reg(uc, UC_ARM64_REG_X0), x1 = reg(uc, UC_ARM64_REG_X1);
    uint64_t x2 = reg(uc, UC_ARM64_REG_X2), result = 0;
    uint64_t flags = reg(uc, UC_ARM64_REG_NZCV) & ~CARRY;
    uint32_t timebase[2] = {1, 1};
    uint8_t buf[256];
    int error = 0;
    switch (call) {
    case -27: result = 0x103; break;
    case -28: result = 0x203; break;
    case -89:
        if (!on_stack(x0, sizeof timebase))
            result = 1;
        else
            check(uc_mem_write(uc, x0, timebase, sizeof timebase));
        break;
    case 1:
        *(int *)status = x0 & 255;
        check(uc_emu_stop(uc));
        return;
    case 3:
        if (x0 != 0)
            error = 9;
        else if (x2 != 1)
            error = 22;
        else if (!on_stack(x1, 1))
            error = 14;
        else {
            ssize_t got = read(0, buf, 1);
            if (got < 0)
                err(125, "read");
            result = got;
            if (got)
                check(uc_mem_write(uc, x1, buf, 1));
        }
        break;
    case 4:
        if (x0 != 1 && x0 != 2)
            error = 9;
        else if (x2 > sizeof buf)
            error = 22;
        else if (uc_mem_read(uc, x1, buf, x2) != UC_ERR_OK)
            error = 14;
        else {
            ssize_t sent = write(x0, buf, x2);
            if (sent < 0)
                err(125, "write");
            result = sent;
        }
        break;
    case 20: result = getpid(); break;
    default: errx(125, "unsupported Darwin call %d", call);
    }
    if (error) {
        result = error;
        flags |= CARRY;
    }
    check(uc_reg_write(uc, UC_ARM64_REG_NZCV, &flags));
    check(uc_reg_write(uc, UC_ARM64_REG_X0, &result));
}

static int run(uc_engine *uc, uint64_t pc) {
    alarm(15);
    int status = -1;
    uc_hook hook;
    check(uc_hook_add(uc, &hook, UC_HOOK_INTR, syscall_hook, &status, 1, 0));
    check(uc_emu_start(uc, pc, 0, 0, 0));
    if (status < 0)
        errx(125, "guest did not exit");
    return status;
}

int main(int argc, char **argv) {
    long copies = 0;
    if (argc == 4 && !strcmp(argv[1], "--fork")) {
        char *end;
        copies = strtol(argv[2], &end, 10);
        if (*end || copies < 1 || copies > 32)
            errx(125, "fork count must be 1..32");
    } else if (argc != 2) {
        errx(125, "usage: runner [--fork N] test.macho");
    }
    uc_engine *uc;
    check(uc_open(UC_ARCH_ARM64, UC_MODE_ARM, &uc));
    uint64_t pc = load(uc, argv[argc - 1]);
    int status = 0;
    if (!copies) {
        status = run(uc, pc);
    } else {
        for (long i = 0; i < copies; i++) {
            pid_t pid = fork();
            if (pid < 0) {
                warn("fork");
                copies = i;
                status = 125;
                break;
            }
            if (!pid)
                _exit(run(uc, pc));
        }
        for (long i = 0; i < copies; i++) {
            int child;
            if (wait(&child) < 0)
                err(125, "wait");
            if (!status)
                status = WIFEXITED(child) ? WEXITSTATUS(child) : 125;
        }
    }
    check(uc_close(uc));
    return status;
}
