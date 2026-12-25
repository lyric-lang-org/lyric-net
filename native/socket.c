#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <sys/socket.h>

// Internal ABI. Descriptors must be nonblocking, with SO_NOSIGPIPE on macOS.
// Positive: progress. Zero: peer EOF on receive. -1: retry on readiness.
// Other negative values encode errno, shifted by one to reserve -1.
static int64_t transfer_result(ssize_t count) {
    if (count >= 0) {
        return count;
    }
    int error = errno;
    if (error == EINTR || error == EAGAIN || error == EWOULDBLOCK) {
        return -1;
    }
    return -(int64_t)error - 1;
}

// A zero-length read cannot distinguish EOF. Reject empty ranges on both paths.
static int valid_range(uint64_t length, uint64_t offset) {
    return offset < length && length <= SIZE_MAX && length - offset <= SSIZE_MAX;
}

int64_t lyric_net_receive(int32_t fd, uint8_t *bytes, uint64_t length, uint64_t offset) {
    if (!valid_range(length, offset)) {
        return -EINVAL - 1;
    }
    return transfer_result(recv(fd, bytes + offset, length - offset, 0));
}

int64_t lyric_net_send(int32_t fd, const uint8_t *bytes, uint64_t length, uint64_t offset) {
    if (!valid_range(length, offset)) {
        return -EINVAL - 1;
    }
    int flags = 0;
#ifdef MSG_NOSIGNAL
    flags = MSG_NOSIGNAL;
#endif
    ssize_t count = send(fd, bytes + offset, length - offset, flags);
    if (count == 0) {
        return -EIO - 1;
    }
    return transfer_result(count);
}

#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <unistd.h>

// Never publish a partially configured descriptor. close can overwrite errno.
static int64_t discard_socket(int fd) {
    int error = errno;
    close(fd);
    return -(int64_t)error - 1;
}

static int64_t configure_socket(int fd) {
    int flags = fcntl(fd, F_GETFL);
    if (flags < 0) {
        return discard_socket(fd);
    }
    if (fcntl(fd, F_SETFL, flags | O_NONBLOCK) < 0) {
        return discard_socket(fd);
    }
    if (fcntl(fd, F_SETFD, FD_CLOEXEC) < 0) {
        return discard_socket(fd);
    }
#ifdef SO_NOSIGPIPE
    int enabled = 1;
    if (setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, sizeof enabled) < 0) {
        return discard_socket(fd);
    }
#endif
    return fd;
}

int64_t lyric_net_listen_local(void) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return -(int64_t)errno - 1;
    }
    struct sockaddr_in address = {0};
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(fd, (struct sockaddr *)&address, sizeof address) < 0) {
        return discard_socket(fd);
    }
    if (listen(fd, 16) < 0) {
        return discard_socket(fd);
    }
    return configure_socket(fd);
}

int64_t lyric_net_port(int32_t fd) {
    struct sockaddr_in address = {0};
    socklen_t size = sizeof address;
    if (getsockname(fd, (struct sockaddr *)&address, &size) < 0) {
        return -(int64_t)errno - 1;
    }
    return ntohs(address.sin_port);
}

int64_t lyric_net_accept(int32_t listener) {
    int fd = accept(listener, NULL, NULL);
    if (fd < 0) {
        return transfer_result(fd);
    }
    return configure_socket(fd);
}

int32_t lyric_net_close(int32_t fd) {
    return close(fd);
}

// Both immediate success and EINPROGRESS transfer a configured descriptor.
// Lyric confirms completion before allowing application I/O in either case.
int64_t lyric_net_connect_local(uint16_t port) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) {
        return -(int64_t)errno - 1;
    }
    int64_t configured = configure_socket(fd);
    if (configured < 0) {
        return configured;
    }
    struct sockaddr_in address = {0};
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    address.sin_port = htons(port);
    int result = connect(fd, (struct sockaddr *)&address, sizeof address);
    if (result < 0 && errno != EINPROGRESS) {
        return discard_socket(fd);
    }
    return fd;
}

// One means connected, zero means pending, negative means terminal failure.
// Never close here: the counted Socket already owns this descriptor.
int32_t lyric_net_finish_connect(int32_t fd) {
    struct pollfd request = {.fd = fd, .events = POLLOUT};
    int ready = poll(&request, 1, 0);
    if (ready < 0) {
        return errno == EINTR ? 0 : -errno;
    }
    if (ready == 0) {
        return 0;
    }
    // Reading SO_ERROR clears it. The caller must retire a failed socket.
    int error = 0;
    socklen_t length = sizeof error;
    if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length) < 0) {
        return -errno;
    }
    if (error != 0) {
        return -error;
    }
    if (!(request.revents & POLLOUT)) {
        return -ECONNABORTED;
    }
    return 1;
}
