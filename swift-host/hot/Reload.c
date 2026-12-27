/* Linked only into apps built with --hot. Loads a patch between two live requests, on the main thread. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>

ssize_t __real_getline(char **line, size_t *capacity, FILE *file);

ssize_t __wrap_getline(char **line, size_t *capacity, FILE *file) {
    static const char reload[] = "[\"reload\",\"", redraw[] = "[\"absent\",\"\\u0000\"]\n";
    ssize_t size = __real_getline(line, capacity, file);
    if (size < (ssize_t)sizeof redraw || strncmp(*line, reload, sizeof reload - 1)) return size;
    char *path = *line + sizeof reload - 1, *end = strchr(path, '"');
    if (!end) return -1;
    *end = 0;
    if (!dlopen(path, RTLD_NOW | RTLD_LOCAL)) return -1;
    strcpy(*line, redraw);
    return sizeof redraw - 1;
}
