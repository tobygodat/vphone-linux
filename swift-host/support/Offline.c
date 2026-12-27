/* Linked only into apps that name a URLSession type. It keeps checks offline: name lookup and
   internet connections fail at once, so the app sees an ordinary URLError. Local sockets still work. */
#define _GNU_SOURCE
#include <dlfcn.h>
#include <errno.h>
#include <netdb.h>
#include <sys/socket.h>

int getaddrinfo(const char *node, const char *service, const struct addrinfo *hints, struct addrinfo **result) {
    (void)node, (void)service, (void)hints;
    *result = 0;
    return EAI_NONAME;
}

int connect(int fd, __CONST_SOCKADDR_ARG address, socklen_t length) {
    const struct sockaddr *target = address.__sockaddr__;
    if (target && length >= sizeof target->sa_family && (target->sa_family == AF_INET || target->sa_family == AF_INET6)) {
        errno = ENETUNREACH;
        return -1;
    }
    int (*next)(int, __CONST_SOCKADDR_ARG, socklen_t) = (int (*)(int, __CONST_SOCKADDR_ARG, socklen_t))dlsym(RTLD_NEXT, "connect");
    return next(fd, address, length);
}
