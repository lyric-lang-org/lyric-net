package net

extern "C" opaque NetWait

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
    func release(self)

    // Discard all registrations. Slot numbers may be reused immediately.
    pub func reset(self)
    // False means timeout. Supply a nonnegative timeout in milliseconds.
    pub func wait(self, timeout_ms: i32) -> Result<bool>
    // Includes hangup and error: attempt I/O to distinguish them.
    pub func ready(self, slot: i32) -> Result<bool>
}

// The caller must destroy the returned wait set.
pub func make_wait_set(limit: i32, var status: Status) -> WaitSet?
