package net

extern "C" opaque NetWait
extern "C" func lyric_net_wait_create(limit: i32) -> ptr<NetWait>
extern "C" func lyric_net_wait_free(state: ptr<NetWait>)
extern "C" func lyric_net_watch(state: ptr<NetWait>, fd: i32, writing: i32) -> i32
extern "C" func lyric_net_wait(state: ptr<NetWait>, timeout_ms: i32) -> i32
extern "C" func lyric_net_ready(state: ptr<NetWait>, slot: i32) -> i32
extern "C" func lyric_net_wait_reset(state: ptr<NetWait>)

// One caller owns this reusable poll buffer. It never closes sockets.
// Reset, register, wait once, then consume readiness before changing peers.
pub class WaitSet {
    state: ptr<NetWait>

    func WaitSet(self, state: ptr<NetWait>) {
        self.state = state
    }

    final func finish(self) {
        self.release()
    }

    private ffi func release(self) {
        lyric_net_wait_free(self.state)
    }

    // Discard all registrations. Slot numbers may be reused immediately.
    pub ffi func reset(self) {
        lyric_net_wait_reset(self.state)
    }

    // False means timeout. Supply a nonnegative timeout in milliseconds.
    pub ffi func wait(self, timeout_ms: i32) -> Result<bool> {
        if timeout_ms < 0 {
            return Result<bool>.Err(Status.error(StatusCode.InvalidArgument, "Negative wait timeout"))
        }
        let count = lyric_net_wait(self.state, timeout_ms)
        if count < 0 {
            let number = -count
            return Result<bool>.Err(Status.error(StatusCode.Unknown, f"Socket wait failed (errno {number})"))
        }
        return Result<bool>.Ok(count > 0)
    }

    // Use existing registrations. Inspect slots only on true: a late wakeup
    // can leave readiness bits set even when expiration wins. Clock and
    // poll failures are errors. If a relative wait ends early, wait again
    // against the same instant rather than starting a fresh interval.
    pub func wait_until(self, const deadline: Deadline) -> Result<bool> {
        var remaining = deadline.remaining_ms()?
        while remaining > 0 {
            let active = self.wait(remaining)?
            remaining = deadline.remaining_ms()?
            if active {
                return Result<bool>.Ok(remaining > 0)
            }
        }
        return Result<bool>.Ok(false)
    }

    // Includes hangup and error: attempt I/O to distinguish them.
    pub ffi func ready(self, slot: i32) -> Result<bool> {
        let result = lyric_net_ready(self.state, slot)
        if result < 0 {
            return Result<bool>.Err(Status.error(StatusCode.OutOfRange, "Invalid wait slot"))
        }
        return Result<bool>.Ok(result != 0)
    }
}

// The caller must destroy the returned wait set.
pub ffi func make_wait_set(limit: i32, var status: Status) -> WaitSet? {
    if limit <= 0 {
        status = Status.error(StatusCode.InvalidArgument, "Expected positive wait capacity")
        return null
    }
    let state = lyric_net_wait_create(limit)
    if state == null {
        status = Status.error(StatusCode.ResourceExhausted, "Cannot allocate wait buffer")
        return null
    }
    status = Status.ok()
    return WaitSet(state)
}
