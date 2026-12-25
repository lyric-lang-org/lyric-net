# 2. Make the connection

![Socket stores one role, a SocketRole value.](connect.png)

- **Socket** still owns one descriptor. All holders see the same private role.
  Closing the socket invalidates the descriptor for all of them.
- **SocketRole** is an enum stored directly in the socket. `Listening` admits
  peers, `Connecting` awaits confirmation and `Connected` permits transfers.
  The role means nothing after close. We already know that a negative
  descriptor is closed.

## Introduction

We tried to connect to a port where we had just closed the listener. The
operating system woke us. We asked for the socket error and got 61, connection
refused on our Mac. We asked again and got zero.

Had somebody started a server? No. Reading `SO_ERROR` clears it.

Imagine two holders of one socket checking the result in turn. If the first
reports the refusal but leaves the socket open, the second might mistake a
cleared error for success. The socket has to remember what happened.

## TL;DR

Start a nonblocking connection to IPv4 loopback. Confirm it before transferring
bytes. If the attempt is pending, watch for writes and check again when the
wait returns. Readiness means **ask now**, not **connected**. On failure close
once. Build a Lyric client that checks the Chapter 1 server's binary echo.

## Decide what each open socket can do

Start with Chapter 1. In `net/common/socket.ly` declare `SocketRole` in package
`net`. Give Socket a private `role` field. Have its adoption constructor take
both a configured descriptor and an initial role. Only the library adopts
raw descriptors. Add two public declarations:

- `connect_local(port: u16) -> Result<Socket>` starts an attempt. Reject zero
  with InvalidArgument. Even an immediately successful start returns a socket
  whose role is Connecting until the caller confirms it.
- `Socket.finish_connect(self) -> Result<bool>` returns true when connected,
  false while pending and an error on failure. Repeating it on a connected
  socket returns true without consulting the OS. Reject a closed socket or a
  listener with FailedPrecondition. Neither rejection starts a connection.

In `net/socket.ly` construct listeners as Listening and accepted peers as
Connected. Only listeners may accept. For send and receive, turn the old
free transfer check into a private method. Check for closure first, require
Connected or return FailedPrecondition, then check the buffer suffix. A valid
descriptor alone no longer answers the question.

Use `pub value class Socket` for the contribution containing the private
method. We tried `class Socket` and got LYC302. Even a contribution adding no
fields must agree with the original class about its lifetime.

## Start once

In `native/socket.c`, make `lyric_net_connect_local` take a `uint16_t` port
and return `int64_t`. Open an IPv4 stream socket. Reuse `configure_socket`
**before** connecting; it already closes on setup failure. Zero-initialize a
`sockaddr_in`, set family `AF_INET`, address `htonl(INADDR_LOOPBACK)` and
port `htons(port)`. Call `connect` once.

A zero result or a failure with `EINPROGRESS` hands the descriptor to Lyric.
For any other connect failure use `discard_socket` to preserve errno and close.
Return negative errno minus one on failure, including socket creation failure.
Declare `extern "C" func lyric_net_connect_local(port: u16) -> i64` in
`net/socket.ly`. The public Lyric wrapper `pub ffi func connect_local` calls
it and decodes a negative result into Unavailable.
Otherwise adopt the descriptor exactly once. From here on C must not close it
behind the holders' backs.

## Confirm before sending

The caller might ask immediately, or pass through a wait and accidentally
check the wrong peer. How can Socket know that its own descriptor is ready?
We spend one extra system call rather than trust a slot number. No new
registration is needed in WaitSet.

Implement `lyric_net_finish_connect` in C with signed 32-bit argument and
result. Include `poll.h`. Use this sequence only for an open Connecting socket:

1. Poll one descriptor for `POLLOUT` with **zero** timeout. Return zero on
   no event or interrupted poll. Return negative errno on other poll failures.
   No pending error yet would not prove that the attempt has finished.
2. On an event, including hangup or error, ask `getsockopt` for `SOL_SOCKET`,
   `SO_ERROR` into an int with its length initialized. Return negative errno
   if the query fails. Otherwise return the negative of any nonzero socket
   error. This is the result of connecting, not the result of the query.
3. With no error require `POLLOUT` in `revents` for success. Return one if
   present, otherwise negative `ECONNABORTED`. A hangup alone won't do.

In Lyric, zero leaves the socket Connecting. One changes the shared role to
Connected. On failure save the positive error number, call `self.close()`
which invalidates the descriptor first, then report the connection error as
Unavailable. A close error mustn't replace the reason the connection failed.
Notice that the completion helper uses negative errno, **not** the start
helper's encoding. No descriptor is being returned this time.

In a separate probe, a send before confirmation failed, two holders both
confirmed success, and after a refused attempt the second holder saw a closed
socket. That checked shared state directly. The public grader below checks
the client's external behavior instead.

## Give the server a customer

Write `examples/framed-client.ly` with the same imports as the server. Read
one decimal port line from `std.io.open_file("/dev/stdin")` before starting
network work. This worked with a pipe on macOS. Read one byte at a time into
a one-byte array. Require one to five digits, a value from 1 through 65535
and a newline. Accumulate in u32 and narrow after checking. Reject early EOF.
Close the input on success. Don't wait for the pipe to close: the sender may
be waiting for you to connect.

Start the socket and create a one-slot wait set. Try `finish_connect` first.
On false, wait for writes before trying again. Each wait resets the batch,
watches the peer for the chosen direction, waits 2,000 milliseconds and checks
the returned slot on activity. Propagate errors. Report DeadlineExceeded on
timeout. This bounds one idle wait, not the whole conversation.

Send `00 03 41 00 ff`. Read exactly five bytes into a separate array, not
into the request you're about to compare it with. For each direction start at
offset zero, wait for the right event before each attempt and advance only by
Progress. Retry preserves the offset. End before five reply bytes means
`Incomplete echo`. A complete but unequal reply means `Wrong echo`. Don't
wait for EOF after five bytes. The server is waiting for your next frame.

Put the exchange in a helper returning Status. If wait-set creation fails,
close the peer. Otherwise save the exchange result, destroy the wait set and
close the peer. Report the exchange failure in preference to a cleanup error.
`?` is convenient inside the helper but would skip cleanup in its caller.

Stable requires main to return unit (LYC305). In the example only, declare
`extern "C" func exit(code: i32)`. Let `ffi func main()` call the function
that owns the resources. After it returns, print the failure message with
`println` and call `exit(1)` on error. On success print `Echo matched` and
return normally. Socket never decides whether the process should exit.

## Exercises

1. Extend Socket and its native adapter. Explain why a second holder cannot
   recover the first holder's error by asking the OS again.
2. Build the client. Run **NET-CLIENT** and retain it alongside **NET-PROGRESS**
   and **NET-FRAMING** from Chapter 1. All three are required. There are no
   chapter-only checks.

`python3 -B graders/client.py CLIENT` starts a fresh client for each case.
It supplies a decimal loopback port and newline on stdin. For the first three
cases the Python listener allows three seconds to accept and another three
for the five request bytes `00 03 41 00 ff`. Each client must finish within
four seconds after the server's reply or decision to stay silent. Require
empty stderr and exactly one line on stdout, including its final LF:

- Exact echo: exit 0, `Echo matched`.
- Last byte changed to `fe`: exit 1, `Wrong echo`. A client that checked only
  length passed the first case and failed here.
- No reply, connection still open: exit 1, `Socket timed out`. A watchdog
  killing the client doesn't count.
- Listener closed before launch: exit 1 within four seconds. Expect either
  `Cannot connect to loopback port P (errno E)` at start or
  `Loopback connection failed (errno E)` on completion. Substitute the actual
  decimal port for P and the platform's decimal `ECONNREFUSED` for E. A bound
  socket that never listened gave us a timeout instead, so we listen and close.

Run in Bash at the project root on macOS with Python 3, C command-line tools,
`lyric` on PATH or `LYRIC` set to its absolute path, and its deployed library
beside it. Allow local loopback and a pseudo-terminal. No credentials, remote
services or fees. The temporary directory is removed on exit.

```bash
(
  set -eu
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  for name in client echo; do
    "${LYRIC:-lyric}" "$PWD/examples/framed-$name.ly" --bind "$PWD/examples" net "$PWD/net" \
      --c-source "$PWD/native/socket.c" --c-source "$PWD/native/wait.c" -o "$d/$name"
  done
  python3 -B graders/client.py "$d/client"
  python3 -B book/launch.py "$d/echo" graders/progress.py graders/framing.py
)
```

Expect exit zero, empty stderr and exactly these newline-terminated lines:

    NET-CLIENT passed
    NET-PROGRESS passed
    NET-FRAMING passed

## Take it for a Spin

Run both ends in Lyric. Python passes the port number to the client, not
one byte of the echo. From the project root in Bash on macOS, use Python 3,
C command-line tools and `lyric` on PATH (or set `LYRIC` to its absolute path)
with the deployed standard library alongside. This uses a pseudo-terminal and
one disposable loopback listener. No credentials, remote traffic or fees.

```bash
(
  set -eu
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  for name in client echo; do
    "${LYRIC:-lyric}" "$PWD/examples/framed-$name.ly" --bind "$PWD/examples" net "$PWD/net" \
      --c-source "$PWD/native/socket.c" --c-source "$PWD/native/wait.c" -o "$d/$name"
  done
  cat > "$d/pair.py" <<'ENDPAIR'
from pathlib import Path
import subprocess, sys
client = Path(__file__).with_name('client')
port = (sys.argv[1] + '\n').encode()
subprocess.run([str(client)], input=port, timeout=6, check=True)
ENDPAIR
  python3 -B book/launch.py "$d/echo" "$d/pair.py"
)
```

Expect `Echo matched`, then about five quiet seconds. The client has finished
checking the reply. The server is still available for another connection
until its idle timeout. The subshell removes both executables and the adapter.
