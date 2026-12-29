package net

extern "C" func lyric_net_monotonic_ns() -> i64

ffi func clock_ns() -> Result<i64> {
    let now = lyric_net_monotonic_ns()
    if now < 0 {
        return Result<i64>.Err(Status.error(StatusCode.Unavailable, "Monotonic clock unavailable"))
    }
    return Result<i64>.Ok(now)
}

// A local expiration instant. Copies share no resources and never restart time.
pub struct Deadline {
    expires_ns: i64

    // Choose an existing instant without sampling the clock or rounding.
    pub func earlier(const self: Deadline, const other: Deadline) -> Deadline {
        if self.expires_ns <= other.expires_ns {
            return copy self
        }
        return copy other
    }

    // Zero means expired. A failed clock read is an error, not expiration.
    // Round a positive fraction up for poll, not down to zero.
    pub func remaining_ms(const self: Deadline) -> Result<i32> {
        let now = clock_ns()?
        if now >= self.expires_ns {
            return Result<i32>.Ok(0)
        }
        let left = self.expires_ns - now
        let millis = 1i64 + (left - 1i64) / 1000000i64
        if millis > 2147483647i64 {
            return Result<i32>.Ok(2147483647)
        }
        return Result<i32>.Ok(millis as i32)
    }
}

// Start once before any work charged to the budget. Zero expires immediately.
// Negative intervals, clock failure and expiration overflow return errors.
pub func deadline_after(timeout_ms: i32) -> Result<Deadline> {
    if timeout_ms < 0 {
        return Result<Deadline>.Err(Status.error(StatusCode.InvalidArgument, "Negative deadline interval"))
    }
    let now = clock_ns()?
    let duration = (timeout_ms as i64) * 1000000i64
    if now > 9223372036854775807i64 - duration {
        return Result<Deadline>.Err(Status.error(StatusCode.OutOfRange, "Deadline out of range"))
    }
    return Result<Deadline>.Ok(Deadline(now + duration))
}
