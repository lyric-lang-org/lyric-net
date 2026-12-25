# 3. Don't restart the clock

```text
Deadline (struct)
    expires_ns: i64     one instant on this machine's monotonic clock
```

The client chooses when its exchange must end. It passes this value to the
wait set. Neither the socket nor the wait set stores it. There is no new
relationship, timer registration or resource to release.

## Introduction

How long can a five-byte reply take if you wait at most two seconds for it?
We sent the first byte immediately and the rest 750 milliseconds apart.
The Chapter 2 client printed `Echo matched` after three seconds.

It did just what we asked. We gave it two seconds **each time it waited**.
The server stops after five seconds with no readiness anywhere in its wait
set. One active peer can keep it running; this does not evict individual
stalled peers. Our client wants a different promise: a byte arriving at the last
moment doesn't buy the peer another two seconds.

## TL;DR

Set one expiration before connecting. Charge connection setup, sending and
receiving to that same budget. Convert the remaining time to a relative
wait just before calling `poll`. Check the clock again before accepting
readiness or a complete reply. Keep the server's relative waits intact.

## Read a clock, not a calendar

Start from the single-module Chapter 2 sources. In `native/wait.c` add
`int64_t lyric_net_monotonic_ns(void)`. Include `<time.h>` and call
`clock_gettime(CLOCK_MONOTONIC, &now)`. A wall clock can be corrected while
we wait. We need elapsed time, not the date. Don't persist the reading or
compare it with one from another machine.

Return seconds times one billion plus nanoseconds. Reject negative seconds
and check seconds against `(INT64_MAX - now.tv_nsec) / 1000000000` before
multiplying. Return −1 on failure, including overflow. The clock reports
facts. It doesn't know how long a request should take.

In `net/time.ly`, still in `package net`, declare the foreign result as
`i64`. Use a package-visible `ffi` helper returning `Result<i64>` to translate
a negative reading to `Unavailable`. A broken clock isn't a timeout.

## Spend one budget

Make `Deadline` a public struct with the field shown above. Use
`pub func deadline_after(timeout_ms: i32) -> Result<Deadline>` to create it.
Reject a negative interval with `InvalidArgument`. Zero expires immediately.
Widen to `i64` **before** multiplying by a million. Check that the clock
reading plus this duration fits signed 64 bits; otherwise return `OutOfRange`.
Store the sum. Copying that sum cannot restart the clock.

Give it `pub func remaining_ms(const self: Deadline) -> Result<i32>`.
Read the clock afresh. At or beyond expiration return zero. Otherwise, for
`left` positive nanoseconds, compute `1 + (left - 1) / 1000000` with integer
arithmetic. One nanosecond still buys a one-millisecond poll. Subtracting
one before division avoids overflow from adding 999,999. Limit the result
to 2,147,483,647 before narrowing. Round only the wait, never the deadline.

In `net/wait.ly` add this method to `WaitSet`:

```lyric
pub func wait_until(self, const deadline: Deadline) -> Result<bool>
```

Use the existing registrations. If no time remains, return false without
polling. Otherwise call `self.wait` with the remaining milliseconds. Propagate
errors. Read the clock again. Even if a socket woke us, return true only if
time remains. If the relative wait timed out early, repeat with the new
remainder. No new registrations, no fresh budget. On false don't use the
slots as ready. This bounds what we accept; it can't force the OS to schedule
our process at a particular instant.

## Change the client, not the socket

In `examples/framed-client.ly` read the port first. Just before `connect_local`
create a deadline with `net.deadline_after(2000)`. Pass it as a `const`
parameter through the exchange to `wait_once`. Replace the relative wait
there with `wait_until`. Keep Chapter 2's connection confirmation, offsets,
error propagation and cleanup. The clock doesn't tell us whether a connection
succeeded, and an expired wait doesn't close the descriptor.

Check the remainder once more after receiving the last byte, before comparing
the reply. A transfer may finish late even after a timely wakeup. Both an
expired wait and an expired final check report `DeadlineExceeded` with
`Socket timed out`. Return through normal cleanup. Don't change the server.

## Exercises

1. Build the clock adapter, deadline, wait method and client. Trace the single
   creation site through all three phases. Loopback usually connects quickly;
   the slow-reply test alone can't tell if you reset the clock at connection.
2. Run all four retained checks. `NET-DEADLINE` takes a client executable.
   Its Python listener verifies the Chapter 2 request `00 03 41 00 ff` and
   echoes one byte at a time, keeping the connection open. At 300 ms gaps
   the client must stay for all five sends, exit 0 and print `Echo matched`.
   At 750 ms gaps require exit 1 and `Socket timed out` between 1.7 and 2.6
   seconds after the listener received the request. Both lines go to stdout
   with one newline and empty stderr. A Python watchdog failure isn't a pass.
   The tolerance allows scheduling delay on a lightly loaded Mac; it isn't
   the API's definition of two seconds. Chapters 1 and 2 give the other checks.

From the project root use Bash on macOS with Python 3, C command-line tools,
loopback, a pseudo-terminal and `lyric` on PATH or `LYRIC` set to its absolute
path with the deployed library beside it. No external service or credentials.

```bash
(
  set -eu
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  for name in client echo; do
    "${LYRIC:-lyric}" "$PWD/examples/framed-$name.ly" --bind "$PWD/examples" net "$PWD/net" \
      --c-source "$PWD/native/socket.c" --c-source "$PWD/native/wait.c" -o "$d/$name"
  done
  python3 -B graders/deadline.py "$d/client"
  python3 -B graders/client.py "$d/client"
  python3 -B book/launch.py "$d/echo" graders/progress.py graders/framing.py
)
```

Expect exit zero, empty stderr and exactly these newline-terminated lines:

    NET-DEADLINE passed
    NET-CLIENT passed
    NET-PROGRESS passed
    NET-FRAMING passed

## Take it for a Spin

Can the client give up while the server is still willing to talk? Send three
bytes over a second and a half, then leave the socket open. From the project
root in Bash on macOS use Python 3, C command-line tools and `lyric` on PATH
(or set `LYRIC` to its absolute path) with the deployed library beside it.
This uses only loopback and deletes the temporary build on exit.

```bash
(
  set -eu
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  "${LYRIC:-lyric}" "$PWD/examples/framed-client.ly" --bind "$PWD/examples" net "$PWD/net" \
    --c-source "$PWD/native/socket.c" --c-source "$PWD/native/wait.c" -o "$d/client"
  python3 - "$d/client" <<'PY'
import socket, subprocess, sys, time
with socket.socket() as server:
    server.bind(('127.0.0.1', 0))
    server.listen(1)
    server.settimeout(4)
    with subprocess.Popen([sys.argv[1]], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, stderr=subprocess.PIPE) as client:
        try:
            client.stdin.write(f'{server.getsockname()[1]}\n'.encode())
            client.stdin.flush()
            peer, _ = server.accept()
            with peer:
                peer.settimeout(3)
                with peer.makefile('rb') as stream:
                    request = stream.read(5)
                    if request != bytes.fromhex('00 03 41 00 ff'):
                        raise RuntimeError(request)
                    for i in range(3):
                        if i:
                            time.sleep(0.75)
                        peer.sendall(request[i:i+1])
                        print('Sent', request[i:i+1].hex())
                    out, err = client.communicate(timeout=1.3)
                    if (client.returncode, out, err) != (1, b'Socket timed out\n', b''):
                        raise RuntimeError(client.returncode, out, err)
                    print(out.decode(), end='')
        finally:
            if client.poll() is None:
                client.kill()
                client.wait()
PY
)
```

    Sent 00
    Sent 03
    Sent 41
    Socket timed out

The client exits 1 deliberately. The demonstration exits 0. After the third
byte, roughly half a second remains, not two fresh seconds.
