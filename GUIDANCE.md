# lyric-net: start with a stalled client

Bill Cox and Cadence want Polyphony and Ensemble to share a small Lyric
networking library. Start with an independent loopback server. Give it a
simple framed echo protocol so a Python client can check exact bytes. The
example owns framing. The library should not know about Chat or actors.

Keep one client halfway through a frame. A second must complete a round trip
before the first sends another byte. Then have a third stop reading. Bound
pending output and show the other clients can still make progress. Check
coalesced frames, partial writes, EOF, idle waiting and shutdown. A send call
is not a frame boundary. Test arbitrary bytes, not just lines of text.

Try an explicit readiness loop. Keep policy and ownership in Lyric; use thin
native adapters for OS calls. A blocking read on a cooperative worker stalls
all its fibers. A quiet socket is not deadlock. Let evidence drive scheduler
or build-tool changes. Use only synthetic data and local disposable endpoints.

Build an independent Python grader alongside the first example. Prove that it
catches a broken implementation for the right reason. Record the tested inputs,
limits, and why the approach changed. The construction book belongs here.
