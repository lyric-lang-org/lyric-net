import net

extern "C" func exit(code: i32)

// Read just one decimal line. The pipe can remain open during the exchange.
func read_port() -> Result<u16> {
    let input = std.io.open_file("/dev/stdin")?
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
            let closed = input.close()
            if !closed.is_ok() {
                return Result<u16>.Err(closed)
            }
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
        return Status.error(StatusCode.DeadlineExceeded, "Socket timed out")
    }
    let ready = batch.ready(slot)?
    if !ready {
        return Status.error(StatusCode.Internal, "Missing ready socket")
    }
    return Status.ok()
}

func exchange(peer: net.Socket, batch: net.WaitSet, const deadline: net.Deadline) -> Status {
    do {
        let connected = peer.finish_connect()?
    } while !connected {
        let waited = wait_once(peer, batch, deadline, true)
        if !waited.is_ok() {
            return copy waited
        }
    }
    let request = [0u8, 3u8, 65u8, 0u8, 255u8]
    var reply: [u8] = []
    reply.resize(len(request))
    for writing in [true, false] {
        var offset = 0u64
        while offset < len(request) {
            let waited = wait_once(peer, batch, deadline, writing)
            if !waited.is_ok() {
                return copy waited
            }
            let transfer = if writing {
                peer.send(request, offset)?
            } else {
                peer.receive(reply, offset)?
            }
            match transfer {
                Progress(amount) => {
                    offset += amount
                }
                Retry => {
                    // Wait again without advancing.
                }
                End => {
                    return Status.error(StatusCode.DataLoss, "Incomplete echo")
                }
            }
        }
    }
    // A final transfer can finish after the last readiness check.
    let remaining = deadline.remaining_ms()?
    if remaining == 0 {
        return Status.error(StatusCode.DeadlineExceeded, "Socket timed out")
    }
    if reply != request {
        return Status.error(StatusCode.DataLoss, "Wrong echo")
    }
    return Status.ok()
}

func run() -> Status {
    let port = read_port()?
    let deadline = net.deadline_after(2000)?
    let peer = net.connect_local(port)?
    var status = Status.ok()
    let batch = net.make_wait_set(1, status)
    if batch == null {
        let _ = peer.close()
        return copy status
    }
    let outcome = exchange(peer, batch!, deadline)
    batch!.destroy()
    let closed = peer.close()
    if !outcome.is_ok() {
        return copy outcome
    }
    return copy closed
}

ffi func main() {
    let outcome = run()
    if !outcome.is_ok() {
        println(outcome.message())
        exit(1)
    }
    println("Echo matched")
}
