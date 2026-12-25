# What the first probes established

The two-byte big-endian length belongs to the echo example, not the transport.
NET-PROGRESS passed a concurrent Python server and timed out on a serial one
at the second client while the first frame was incomplete. The first client
had already completed a round trip. Connecting alone proves nothing about
application progress. The serial fixture saw a reset during teardown. A raw
byte echo could still pass; this is not yet proof of frame handling.

An initial native socket-pair probe distinguished retry, EOF and invalid ranges.
Stable rejected ly_net_receive at 1:17 (LYC306): ly_ is reserved by the runtime.
Renamed both exports to lyric_net_*. With --c-source native/socket.c, a Lyric
caller received XY at offset 2 in abcd, observed abXY, and sent bXY from offset
1. The writable array crosses as ref [u8], lowered to pointer and length before
the offset. These are synchronous borrows. Reject empty ranges to distinguish
zero-length requests from receive EOF.

The next native probe opened a loopback TCP listener on a system-assigned
port. Empty accept reported retry. Both the listener and accepted descriptor
were nonblocking and close-on-exec; explicitly closing the accepted end gave
the client EOF. Configure each accepted descriptor independently. Close on
setup failure and preserve the original errno. The probe used Python and the
compiled C adapter, not a Lyric TCP server. No partial-send proof yet.

Stable rejected a foreign [i32] parameter (LYC306). Keep pollfd scratch in
native storage rather than encoding descriptors into bytes. Rebuild interests
for each wait. The scratch borrows sockets, never owns or closes them. Native
probes covered idle reads, capacity, EOF, reset and writable readiness.

An ordinary Lyric EventLoop with a finalizer released the opaque wait buffer
once in a counted test build. The peer received alive after loop.destroy().
No independent reference-counted owner was needed. The first probe used ! on
write_once, which returns Result<u64>, not a nullable handle (LYC304); match
Ok and Err instead. The test did not run a multi-client Lyric server.

The subsequent experiments/framed-echo.ly passed NET-PROGRESS and NET-FRAMING
on loopback. Initialize the header array before calling any method on it
(LYC328), and initialize the whole connection before attaching it. Retire
failed connections after traversal via a nonowning list. Half-close after a
complete prefix and truncated header or body; require the complete replies
then EOF. A raw byte echo failed specifically on the incomplete header.

A disposable adapter with reduced socket buffers traced actual positive send
counts. In one loopback run the large reply progressed by sixteen writes of
4096 bytes. A second socket sent its four-byte reply before the first sent
its final byte. Both replies matched exactly. Advance by bytes accepted, not
bytes requested. This demonstrates interleaving under pressure, not a portable
chunk size, sustained memory bound or fairness guarantee. The reusable library
is still to come.

## First library boundary: one socket, many holders

Bill and Cadence chose a counted Socket so the library need not know which
applications store it. Copies share one descriptor and its closed state.
Explicit close ends use for everyone; invalidate before calling the OS, even
on failure, because retrying could close a reused descriptor. Finalization
is a fallback, not a deadline. The application decides when service ends.

A disposable adapter counted successful OS closes and reported failure after
the first. Closing through an alias exposed that failure; closing through the
original succeeded without another OS close. A second listener relied on
cleanup. Expecting two closes immediately after its match failed: Stable
showed one there and two after the enclosing function returned. This is an
observation, not a promise about temporary lifetimes or a real OS error.

## Library-backed echo

Socket reports byte progress, retry or receive EOF separately from failure.
On loopback an idle receive retried; after half-close the peer still sent
00 51 FF back from a nonzero offset. EOF is directional.

WaitSet owns only poll scratch. Stable rejected an ordinary handle in
Result<WaitSet> (LYC306); return WaitSet? with a Status output instead of
changing ownership or exposing partially initialized objects. Destroying the
set after a timeout left the listener usable. Keep sockets open throughout
dispatch. Slots expire at reset. Retire peers after traversal and accept last.

Stable built examples/framed-echo.ly with the net binding and both native
adapters. NET-PROGRESS and NET-FRAMING passed on one server, which exited
zero without further output. This does not prove reclamation before exit or
progress under sustained output pressure. The application, not net, limits
itself to one frame per peer and stops reading while writing.

## Three clients, one byte pending

A disposable socket adapter limited SO_SNDBUF to 4096 and traced each real
send request and result. Clients requested 4096-byte receive buffers. After
one round trip the first client withheld two bytes. A second sent a 65,537-byte
frame and stopped reading. Sixteen sends accepted 4096 bytes each. While the
last byte was still pending, a third client completed 32 four-byte exchanges
and the first finished its frame and got its nine-byte reply. The last send
accepted one byte. All replies matched. Count bytes accepted by send, not
bytes requested or assumed delivered. This is one observed schedule, not a
portable fairness or memory bound. One frame limits logical data per peer,
not allocation capacity or kernel queues.

## Observe cleanup before exit

Keep three clients connected after a verified exchange on each. Disposable
adapters traced four configured descriptors, a timeout with four registrations,
release of the same wait allocation, and four successful closes matching the
opens. Pause inside the adapter after the fourth close: all three clients saw
EOF while the process was still alive. Release the pause; the server exited
zero without further output. This distinguishes idle teardown from OS cleanup
at exit. It does not test cancellation, a failed wait or a partial reply.

## Buffer reuse on one connection

A disposable example printed length and capacity after each resize and
truncate. Four cycles alternating 65,535-byte and one-byte payloads echoed
exactly. Length went from 65,537 to 2 to 3 to 2 each cycle. Capacity stayed
at 65,537 after the first resize. Truncation retained space for reuse; this
sequence does not establish an allocation ceiling for other growth patterns
or a bound on process memory.

## Chapter 1 verification

Bill Cox approved the chapter and walkthrough. After independent code review,
the revised macOS reference passed NET-PROGRESS and NET-FRAMING and the
standalone walkthrough in separate fresh shells. The walkthrough returned
`00 03 41 00 ff 00 00`. Both commands exited zero with empty stderr.

After teaching review, a confined student built a separate implementation
from the public teaching, checks and tools without reference sources. Its
launcher failed at `pty.openpty()` before starting the server. Neither grader
ran against that build. Bill accepted compilation as provisional evidence for
advancing; independent behavior remains unverified. The trial prompted clearer
instructions on library-relative imports, in-class finalizers and terminal
setup. The displayed Bash commands did not change.
