package net

import common

extern "C" func lyric_net_wait_create(limit: i32) -> ptr<NetWait>
extern "C" func lyric_net_wait_free(state: ptr<NetWait>)
extern "C" func lyric_net_watch(state: ptr<NetWait>, fd: i32, writing: i32) -> i32
extern "C" func lyric_net_wait(state: ptr<NetWait>, timeout_ms: i32) -> i32
extern "C" func lyric_net_ready(state: ptr<NetWait>, slot: i32) -> i32
extern "C" func lyric_net_wait_reset(state: ptr<NetWait>)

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

ffi func WaitSet.release(self) {
    lyric_net_wait_free(self.state)
}

pub ffi func WaitSet.reset(self) {
    lyric_net_wait_reset(self.state)
}

pub ffi func Socket.watch(self, batch: WaitSet, writing: bool) -> Result<i32> {
    if self.descriptor < 0 {
        return Result<i32>.Err(Status.error(StatusCode.FailedPrecondition, "Socket is closed"))
    }
    let slot = lyric_net_watch(batch.state, self.descriptor, if writing { 1 } else { 0 })
    if slot < 0 {
        return Result<i32>.Err(Status.error(StatusCode.ResourceExhausted, "Wait buffer full"))
    }
    return Result<i32>.Ok(slot)
}

pub ffi func WaitSet.wait(self, timeout_ms: i32) -> Result<bool> {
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

pub ffi func WaitSet.ready(self, slot: i32) -> Result<bool> {
    let result = lyric_net_ready(self.state, slot)
    if result < 0 {
        return Result<bool>.Err(Status.error(StatusCode.OutOfRange, "Invalid wait slot"))
    }
    return Result<bool>.Ok(result != 0)
}
