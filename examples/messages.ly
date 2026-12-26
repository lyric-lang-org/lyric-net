import net

extern "C" func exit(code: i32)

// Read just one decimal line. The pipe can remain open during the exchange.
func read_port(input: std.io.File) -> Result<u16> {
    var digit = [0u8]
    var number = 0u32
    var count = 0
    while count <= 5 {
        let n = input.read(digit)?
        if n == 0u64 {
            return Result<u16>.Err(Status.error(StatusCode.InvalidArgument, "Missing port newline"))
        }
        let c = digit[0]
        if c == 10u8 && number > 0u32 && number <= 65535u32 {
            return Result<u16>.Ok(number as u16)
        }
        if c < '0' || c > '9' {
            return Result<u16>.Err(Status.error(StatusCode.InvalidArgument, "Invalid port"))
        }
        number = number * 10u32 + ((c - '0') as u32)
        count += 1
    }
    return Result<u16>.Err(Status.error(StatusCode.InvalidArgument, "Invalid port"))
}

func wait_once(peer: net.Socket, batch: net.WaitSet, const deadline: net.Deadline, writing: bool) -> Status {
    batch.reset()
    let slot = peer.watch(batch, writing)?
    let active = batch.wait_until(deadline)?
    if !active {
        return Status.error(StatusCode.DeadlineExceeded, "Operation timed out")
    }
    let ready = batch.ready(slot)?
    if !ready {
        return Status.error(StatusCode.Internal, "Missing ready socket")
    }
    return Status.ok()
}

func confirm(peer: net.Socket, batch: net.WaitSet, const deadline: net.Deadline) -> Status {
    do {
        let connected = peer.finish_connect()?
    } while !connected {
        let waited = wait_once(peer, batch, deadline, true)
        if !waited.is_ok() {
            return copy waited
        }
    }
    return Status.ok()
}

// Only the local TCP stack accepts these bytes. No remote acknowledgment.
func write_frame(peer: net.Socket, batch: net.WaitSet, const frame: [u8]) -> Status {
    let deadline = net.deadline_after(1000)?
    var offset = 0u64
    while offset < len(frame) {
        let waited = wait_once(peer, batch, deadline, true)
        if !waited.is_ok() {
            return copy waited
        }
        match peer.send(frame, offset)? {
            Progress(amount) => {
                offset += amount
            }
            Retry => {
                // Keep both the offset and the deadline.
            }
            End => {
                return Status.error(StatusCode.DataLoss, "Unexpected send end")
            }
        }
    }
    let left = deadline.remaining_ms()?
    if left == 0 {
        return Status.error(StatusCode.DeadlineExceeded, "Late send")
    }
    return Status.ok()
}

// A failed frame may have left a prefix on the stream. Never reuse it.
func send_message(peer: net.Socket, batch: net.WaitSet, const frame: [u8]) -> Status {
    let sent = write_frame(peer, batch, frame)
    if !sent.is_ok() {
        let _ = peer.close()
    }
    return copy sent
}

// Use an unbuffered control channel, separate from the TCP stream.
func report(const line: [u8]) -> Status {
    let written = std.io.write_once(1, line)?
    if written != len(line) {
        return Status.error(StatusCode.DataLoss, "Short status write")
    }
    return Status.ok()
}

func messages(input: std.io.File, peer: net.Socket, batch: net.WaitSet) -> Status {
    var command = [0u8]
    do {
        let count = input.read(command)?
    } while count != 0u64 {
        let kind = command[0]
        if kind == 'Q' {
            return Status.ok()
        }
        var frame = [0u8, 0u8, 0u8, 3u8, kind, 0u8, 255u8]
        if kind == 'L' {
            // 0x01000000 payload bytes. Grow from just the four-byte header.
            frame = [1u8, 0u8, 0u8, 0u8]
            frame.resize(16777220u64)
        } else if kind != 'A' && kind != 'B' {
            return Status.error(StatusCode.InvalidArgument, "Unknown message")
        }
        let sent = send_message(peer, batch, frame)
        if sent.code() == StatusCode.DeadlineExceeded {
            let notice = report("Send timed out\n")
            if !notice.is_ok() {
                return copy notice
            }
            // Let the observer prove EOF before process exit. Never send again.
            let last = input.read(command)?
            if last != 1u64 || command[0] != 'Q' {
                return Status.error(StatusCode.InvalidArgument, "Expected Q")
            }
            return copy sent
        }
        if !sent.is_ok() {
            return copy sent
        }
        let notice = report("Sent\n")
        if !notice.is_ok() {
            return copy notice
        }
    }
    return Status.ok()
}

func session(input: std.io.File) -> Status {
    let port = read_port(input)?
    let setup = net.deadline_after(2000)?
    let peer = net.connect_local(port)?
    var status = Status.ok()
    let batch = net.make_wait_set(1, status)
    if batch == null {
        let _ = peer.close()
        return copy status
    }
    let connected = confirm(peer, batch!, setup)
    let outcome = if connected.is_ok() {
        messages(input, peer, batch!)
    } else {
        copy connected
    }
    batch!.destroy()
    let closed = peer.close()
    if !outcome.is_ok() {
        return copy outcome
    }
    return copy closed
}

func run() -> Status {
    let input = std.io.open_file("/dev/stdin")?
    let result = session(input)
    let closed = input.close()
    if !result.is_ok() {
        return copy result
    }
    return copy closed
}

ffi func main() {
    let outcome = run()
    if !outcome.is_ok() {
        exit(1)
    }
}
