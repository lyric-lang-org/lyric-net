# lyric-net

Nonblocking TCP on IPv4 loopback for Lyric. The library handles sockets,
readiness and time. Your application chooses the message format and decides
which operations share a deadline. This is not an encrypted or authenticated
transport.

- `net.Socket` shares one descriptor across counted handles. Closing any
  handle closes it for all. A writable connection attempt can still have
  failed: use `finish_connect` to check the outcome.
- `net.WaitSet` owns its wait buffer, not the sockets. Keep sockets open
  through the readiness pass and destroy the wait set when done.
- `net.Deadline` stores a monotonic expiration time. A connection can sit
  idle between messages without spending the next message's send budget.

## Build a local client

**Review the native code before building.** [lyric.json](lyric.json) supplies
[native/socket.c](native/socket.c) and [native/wait.c](native/wait.c).
Lyric's memory checks don't extend into C. The manager includes native
sources from all declared projects, even transitive ones you don't import.

From this checkout on Apple silicon macOS, use Bash, Python 3, Apple command
line tools and [ly](https://github.com/lyric-lang-org/ly) with Chapter 5
support (`766a88e` or a compatible successor). Older managers reject
`c_sources`. Put `ly` on PATH with its matched `lyric` and deployed `stdlib`
beside it, or set `LYRIC` to the absolute path of a compatible compiler.

This creates a disposable app, builds it, then runs the client against a
Python test server on loopback. No downloads or credentials are needed.

```bash
(
  set -euo pipefail
  net=$(pwd -P)
  d=$(mktemp -d)
  trap 'rm -rf "$d"' EXIT
  mkdir "$d/src"
  cp examples/framed-client.ly "$d/src/main.ly"
  python3 - "$net" "$d/lyric.json" <<'PY'
import json, sys
with open(sys.argv[2], 'w') as manifest:
    json.dump({'source': 'src', 'dependencies': {'net': sys.argv[1]}}, manifest)
PY
  (CDPATH= cd "$d" && ly build)
  python3 -B graders/client.py "$d/a.out"
)
```

Expect `NET-CLIENT passed`. The app names only the library checkout. Its
`import net` makes the module visible; the library manifest supplies both
native source files. The check covers a binary echo, a changed reply byte,
a silent peer and a refused connection.

## Learn how it works

The [construction book](book/README.md) builds the library and examples
from socket ownership through partial transfers and per-message deadlines.
[Chapter 3](book/03-deadline.md#exercises) runs all five retained checks
using the compiler directly. The [early experiment](experiments/framed-echo.ly)
is historical; use [the library-backed server](examples/framed-echo.ly)
for the two-byte echo protocol.

[Apache License 2.0](LICENSE)
