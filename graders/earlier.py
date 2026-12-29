"""NET-EARLIER: compile a public client with a controlled monotonic clock."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

CLOCK = '''
#include <stdint.h>
static int64_t now;
int64_t lyric_net_monotonic_ns(void) { return now; }
void set_test_time(int64_t ns) { now = ns; }
'''
CLIENT = '''
import net
extern "C" func set_test_time(ns: i64)

ffi func advance(ns: i64) {
    set_test_time(ns)
}

func probe() -> Status {
    let a = net.deadline_after(1)?
    advance(1i64)
    let b = net.deadline_after(1)?
    let ab = a.earlier(b)
    let ba = b.earlier(a)
    advance(1000000i64)
    println(ab.remaining_ms()?)
    println(ba.remaining_ms()?)
    println(a.remaining_ms()?)
    println(b.remaining_ms()?)
    return Status.ok()
}

func main() {
    let status = probe()
    if !status.is_ok() {
        println("clock failure")
    }
}
'''

if len(sys.argv) != 2:
    sys.exit('usage: earlier.py path/to/net/time.ly')
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp).resolve()
    module = root / 'net'
    app = root / 'app'
    module.mkdir()
    app.mkdir()
    (module / 'time.ly').write_bytes(Path(sys.argv[1]).read_bytes())
    (app / 'main.ly').write_text(CLIENT)
    clock = root / 'clock.c'
    clock.write_text(CLOCK)
    exe = root / 'probe'
    subprocess.run([os.environ.get('LYRIC', 'lyric'), app, '--bind', app,
                    'net', module, '--c-source', clock, '-o', exe], check=True, timeout=60)
    result = subprocess.run([exe], capture_output=True, timeout=5)
    if (result.returncode, result.stdout, result.stderr) != (0, b'0\n0\n0\n1\n', b''):
        sys.exit(f'NET-EARLIER: expected ab,ba,a,b = 0,0,0,1; got {result}')
print('NET-EARLIER PASS')
