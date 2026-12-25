#include <poll.h>
#include <stdint.h>
#include <stdlib.h>
#include <errno.h>

// Scratch for a single caller. Never owns or closes a socket.
typedef struct {
    int32_t capacity;
    int32_t count;
    struct pollfd entries[];
} NetWait;

NetWait *lyric_net_wait_create(int32_t capacity) {
    if (capacity <= 0 || (size_t)capacity > (SIZE_MAX - sizeof(NetWait)) / sizeof(struct pollfd)) {
        return NULL;
    }
    NetWait *wait = malloc(sizeof(NetWait) + (size_t)capacity * sizeof(struct pollfd));
    if (wait != NULL) {
        wait->capacity = capacity;
        wait->count = 0;
    }
    return wait;
}

void lyric_net_wait_free(NetWait *wait) {
    free(wait);
}

void lyric_net_wait_reset(NetWait *wait) {
    wait->count = 0;
}

int32_t lyric_net_watch(NetWait *wait, int32_t fd, int32_t writing) {
    if (fd < 0 || wait->count == wait->capacity) {
        return -1;
    }
    int32_t index = wait->count++;
    wait->entries[index] = (struct pollfd){fd, writing ? POLLOUT : POLLIN, 0};
    return index;
}

int32_t lyric_net_wait(NetWait *wait, int32_t timeout_ms) {
    int n = poll(wait->entries, wait->count, timeout_ms);
    return n < 0 ? -errno : n;
}

// Error and hangup also need service: let the next I/O reveal bytes, EOF or failure.
int32_t lyric_net_ready(NetWait *wait, int32_t index) {
    if (index < 0 || index >= wait->count) {
        return -1;
    }
    return wait->entries[index].revents != 0;
}
