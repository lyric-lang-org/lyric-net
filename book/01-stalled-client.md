# 1. Serve the second client

![Server owns clients and marks some for retirement. Server and Connection hold sockets. WaitSet owns native scratch and depends on sockets staying open.](echo.png)

- **Server** owns the live connections through `clients`. Its second list,
  `retiring`, names connections to remove after traversal. It owns none of them.
  Lyric maintains each membership at both ends. The server also holds the listener.
- **Connection** remembers where one peer stopped: a socket, a frame buffer,
  an offset, a direction and a slot valid for this wait only.
- **Socket** is a counted value class. Two holders share one open or closed
  state. Neither needs to tell the socket what kind of object holds it.
- **WaitSet** is an ordinary object owned by the caller. Its **NetWait** is
  native storage for a batch of poll requests. The numbers in it borrow open
  descriptors; they don't retain the sockets.

## Introduction

Our server had sent 65,536 bytes of a reply. One byte remained. The client
wasn't reading. Should we finish that last byte before serving anyone else?

In a loopback experiment another client completed 32 exchanges while that
byte was still pending. Then the slow reader got the entire reply in order.
The important decision was where to put the unfinished work. Leave it with
the connection, and the server can go back to work for everybody.

## TL;DR

Build a small nonblocking TCP library and give it a customer. The library
reports readiness and byte counts. The customer echoes complete binary frames
and discards a final fragment. Give each ready connection one transfer attempt
per pass. When nobody can progress, let the operating system wait.

## Decide what a byte means

Try this stream, in hexadecimal:

    00 03 41 00 ff   00 00   00 04 42

The first two bytes give an unsigned length, high byte first. The first
payload is three bytes, including a zero. The second is empty. The third
promises four bytes but supplies only one. If the sender ends its output
here, return the first seven bytes and then close. Never echo that last header.

TCP gives us the bytes in order. It doesn't tell us where a message ends.
One write may supply several frames; the first read may give us just `00`.
That's why the length belongs in the example, not in the library.

## Make a socket safe to hold

Put `net/socket.ly` and `net/wait.ly` in `package net`. These are two files
in one module. Keep each operation's contract beside its body. The files
already see each other's declarations; neither needs an import. A Common
module would help if two independent modules needed the same contracts.
Here it would just give every customer a second import.

In the example, write `import net`. The build command binds that name to
`net/`, so the compiler loads both files. Keep foreign calls out of the server.

Start in `native/socket.c`. Create an IPv4 TCP listener bound to 127.0.0.1,
port zero. Listen and use `getsockname` and `ntohs` to discover the assigned
port. Configure **each** new descriptor, including each accepted one, before
handing it out. Preserve file status flags when adding `O_NONBLOCK`.
Set the descriptor flag `FD_CLOEXEC` separately. Suppress SIGPIPE on the socket on macOS so a lost reader
produces an error rather than killing the server. On setup failure save the
error, close the new descriptor and report the original error.

Use a private signed 32-bit descriptor with a package-only adoption constructor.
Wrap each successful acquisition exactly once. Expose these contracts:

- `listen_local()` returns `Result<Socket>`; `local_port()` returns `Result<u16>`.
- `accept()` returns `Result<Socket?>`. An empty queue or interrupted attempt
  gives `Ok(null)`. Zero is a valid descriptor. An accepted socket survives
  listener closure. Other failures give `Err`, including use after close.
- `close()` returns `Status`. If already closed, succeed. Otherwise save the
  number and mark the shared field invalid **before** calling close once.
  Report failure but never retry that number. It could already refer to a
  different connection. The final hook invokes the same method and explicitly
  discards its status. There's no caller left to handle it. Define the whole
  `final func finish(self)` inside Socket. Its body can use
  `let _ = self.close()`. Don't split the final hook like an ordinary method.

Bill pointed out the advantage of counting here: a library can't predict all
the objects that might hold a socket. But a counted handle isn't a shutdown
schedule. In a probe, the last close we expected after a match was visible
only after the containing function returned. Explicitly close at retirement.

## Take one step

`receive(var bytes: [u8], offset: u64)` and `send(const bytes: [u8], offset: u64)`
each return `Result<Transfer>`. Require an open socket and an offset strictly
below length. A zero-length receive would make a zero result ambiguous.

Use the compiler's byte-array foreign convention: pointer and length, followed
by the separate offset. Check bounds before pointer arithmetic in C, including
representability of the length and transfer size. Never save the pointer.
Use a library prefix such as `lyric_net_`; `ly_` is reserved for the runtime.

For one `recv` or `send`, return a signed 64-bit count. Reserve −1 for
would-block or interruption and encode other errors as −errno−1. Translate at
the Lyric boundary: positive becomes `Progress(count: u64)`, −1 becomes
`Retry`, zero from receive becomes `End`. Treat a zero send as failure and
return `Err` for failures. Don't expose negative counts to the application.

`End` means the peer has finished sending. It may still be listening. Our
server can retire on `End` because it never reads while it owes a reply.

## Wait without keeping another list of clients

A fiber blocked inside a system call can stall the entire worker. Instead,
collect all the work that could wake us and make one blocking call to `poll`.
The application already knows its clients. It needs scratch space, not a
second registry.

Keep the `pollfd` array in `native/wait.c`. The foreign interface accepts byte
buffers, not arbitrary arrays of integers. Rather than invent a byte encoding,
allocate an opaque NetWait with capacity, used count and room for that many
entries. Check allocation size before multiplying. Free it in the WaitSet
finalizer without closing any descriptors. Keep the hook inside the class:
call `self.release()` there. Define `private ffi func release(self)` on
WaitSet to call `lyric_net_wait_free(self.state)`. Stable rejected both
orders of `ffi` and `final`. Keeping the helper private also prevents other
code in the package from freeing the buffer through that method.

An ordinary WaitSet has one owner. Trying to return `Result<WaitSet>` failed
with LYC306: an enum payload can't hold that ordinary handle. Keep the owner.
Return `WaitSet?` from `make_wait_set(limit: i32, var status: Status)`, with
null and InvalidArgument for nonpositive capacity or ResourceExhausted for
allocation failure. On success set OK and return a fully initialized object.

Declare `extern "C" opaque NetWait` in `net/wait.ly`. Give WaitSet a
package-visible `state: ptr<NetWait>` field. Put `watch` inside Socket in
`net/socket.ly`. As a Socket method it can read its private descriptor;
as part of package `net` it can pass `batch.state` to the native adapter.
The application needs neither number nor pointer.

1. `reset()` forgets the last batch. `Socket.watch(batch, writing)` checks
   for closure and appends a read or write request with cleared result flags.
   Return its zero-based i32 slot or an error if full. Watch for writes only
   when output is pending. An idle socket is often writable all day.
2. `wait(timeout_ms)` rejects negative timeouts. Native wait returns the
   ready count or negative errno. Return `Ok(false)` for timeout, `Ok(true)`
   for activity and an error for failure, including interruption.
3. `ready(slot)` rejects indices outside the current count. Count hangup and
   error events as ready too. Try the operation to learn what happened;
   even after a wakeup it may return `Retry`.

Keep every registered socket open until you've consumed the results. Reset
before registering again. Slot zero can name someone else in the next pass.

## Build the customer

In `examples/framed-echo.ly`, give Server two maintained doubly linked lists.
The owning `clients` link sets `Connection.owner`; the nonowning `retiring`
link sets `Connection.retirement`. Construct each connection with its server
and socket. Initialize slot to −1, offset to zero, writing to false and bytes
to two zero bytes before appending to `clients`. Resizing an uninitialized
array doesn't construct it.

On each ready peer, try one send if writing, otherwise one receive. On retry
leave the state alone. On error or end mark the peer for retirement. Advance
by the actual count. If the offset hasn't reached the buffer length, stop
there. Otherwise:

- **Header complete:** widen before computing `256 × first + second`. For a
  nonempty body resize to two plus that length and **leave the offset at two**.
  The header stays in place. An empty frame is already complete.
- **Frame complete:** switch to writing at offset zero. Echo header and body
  straight from the same buffer. Don't read ahead.
- **Reply complete:** truncate to two, switch to reading and reset offset to
  zero. Truncation reuses storage. In eight alternating large and tiny echoes
  we saw capacity stay at 65,537 bytes after the first maximum frame. That's
  an observation, not a bound on process memory or kernel buffers.

In `run`, open the listener and make a 17-slot wait set. Check the nullable
result before constructing Server. Print just the assigned decimal port and
newline on stdout. Repeat this pass in `Server.tick`:

1. Reset. Below 16 clients watch the listener for reads. At capacity omit it:
   a queued connection could otherwise keep waking us. Register every peer
   for its current direction and save its slot.
2. Wait 5,000 milliseconds. End service on timeout. This is an idle timeout
   for the whole batch, not a deadline on each client.
3. Remember whether the registered listener is ready. Visit the clients once,
   stepping ready peers and appending failed or finished ones to `retiring`.
4. After traversal destroy the first retiring peer until none remain. Its
   finalizer closes the socket; generated cleanup detaches both links. Reread
   the list rather than following a handle into a destroyed object.
5. If the listener was ready, try one accept. Attach a non-null result last:
   a new descriptor can reuse a number whose readiness belonged to an old peer.

Propagate registration, wait, slot and listener errors out of service. Save
that outcome before destroying the wait set and then the server on either
path. Server's finalizer closes the listener; generated destruction takes care
of remaining clients. Return a copy of the saved outcome. Have main report an
error message on stdout, so exit status alone isn't proof of a clean run.
In a separate instrumented trial all three connected clients saw EOF while
the process was still alive. The trace showed four successful closes and the
wait buffer release. The public checks below don't measure that.

## Exercises

1. Build the two native adapters and the two files of the `net` module described
   above. Build the example as a separate customer. Explain why a slot cannot
   identify a client across resets and why retiring a peer closes its socket.
2. Run both required, retained checks. There are no chapter-only checks.
   **NET-PROGRESS** completes an exchange, withholds the last two bytes of
   the next frame, checks a second client's two replies, then resumes the first.
   Each expected byte sequence gets one three-second deadline, not three seconds
   per byte. A serial server failed on the second client. Raw echo could pass.
   **NET-FRAMING** therefore sends two complete frames including an empty one
   followed by a truncated header, then repeats with a truncated body on a new
   connection. After each half-close both complete replies must arrive
   within one three-second budget, in as many reads as needed. A final one-byte
   read gets a fresh three seconds and must return EOF. Raw echo leaked the
   partial header.
   Sending frames together doesn't require TCP to deliver them in one read.

Run in Bash at the project root on macOS with Python 3, the C command-line
build tools and the Lyric compiler with its deployed standard library. Put
`lyric` on PATH or set `LYRIC` to its absolute path. Allow local loopback and
a pseudo-terminal. Both examples here use temporary files and synthetic data;
neither needs credentials, downloads or paid services. The launcher opens the
pseudo-terminal before starting the server so the port line is visible promptly.
If `pty.openpty()` fails, no server or grader has run. Report a setup failure,
not a failed connection.

```bash
(
  set -eu
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  "${LYRIC:-lyric}" "$PWD/examples/framed-echo.ly" --bind "$PWD/examples" net "$PWD/net" \
    --c-source "$PWD/native/socket.c" --c-source "$PWD/native/wait.c" -o "$d/echo"
  python3 -B book/launch.py "$d/echo" graders/progress.py graders/framing.py
)
```

The launcher reads the server's port on a terminal and runs each Python file
with that decimal port as its sole argument. Expect exit zero throughout,
empty stderr and exactly these two newline-terminated lines on stdout:

    NET-PROGRESS passed
    NET-FRAMING passed

Allow five quiet seconds for the server to exit. No further server output is
allowed. A timeout, crash or unrelated refusal isn't a pass. Neither grader
forces a short write or proves fairness under sustained load.

## Take it for a Spin

Can you get a reply after you stop sending? From the project root in Bash on
macOS, with Python 3, C command-line tools and `lyric` on PATH (or `LYRIC`
set to its absolute path with its library alongside), paste this block. It
builds a disposable executable, opens a local loopback listener and uses a
pseudo-terminal to read its port. No remote traffic, credentials or fees.
The subshell cleans up its temporary files on exit.

```bash
(
  set -eu
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  "${LYRIC:-lyric}" "$PWD/examples/framed-echo.ly" --bind "$PWD/examples" net "$PWD/net" \
    --c-source "$PWD/native/socket.c" --c-source "$PWD/native/wait.c" -o "$d/echo"
  cat > "$d/client.py" <<'PY'
import socket, sys
wire = bytes.fromhex('00 03 41 00 ff 00 00 00 04 42')
with socket.create_connection(('127.0.0.1', int(sys.argv[1])), timeout=3) as peer:
    peer.sendall(wire)
    peer.shutdown(socket.SHUT_WR)
    with peer.makefile('rb') as replies:
        answer = replies.read(8)
print(answer.hex(' '))
if answer != wire[:7]:
    raise SystemExit('expected just the two complete frames')
PY
  python3 -B book/launch.py "$d/echo" "$d/client.py"
)
```

Expect `00 03 41 00 ff 00 00`, then a five-second pause before the prompt
returns. We asked for eight bytes. Getting only seven tells us the server
ended its output. The empty frame came back; the unfinished one didn't.
