"""Run a loopback example and give each Python client its announced port."""
import os
import pty
import select
import subprocess
import sys
import time


def run(executable, clients):
    # A terminal makes println visible before the server exits. Keep the
    # slave open until we've inspected the final output (no terminal EOF).
    master, slave = pty.openpty()
    try:
        with subprocess.Popen([executable], stdout=slave, stderr=subprocess.PIPE) as server:
            try:
                deadline = time.monotonic() + 5
                line = b''
                while len(line) < 7 and not line.endswith(b'\n'):
                    remaining = deadline - time.monotonic()
                    if remaining <= 0 or not select.select([master], [], [], remaining)[0]:
                        raise RuntimeError(f'incomplete port announcement: {line!r}')
                    line += os.read(master, 1)
                port = line.rstrip(b'\r\n')
                if not port.isdigit() or line != port + b'\r\n' or not 0 < int(port) <= 65535:
                    raise RuntimeError(f'unexpected announcement: {line!r}')
                for client in clients:
                    subprocess.run([sys.executable, '-B', client, port.decode()],
                                   check=True, timeout=20)
                _, errors = server.communicate(timeout=9)
                extra = os.read(master, 256) if select.select([master], [], [], 0)[0] else b''
                if server.returncode or errors or extra:
                    raise RuntimeError((server.returncode, errors, extra))
            finally:
                if server.poll() is None:
                    server.kill()
                    server.wait()
    finally:
        os.close(slave)
        os.close(master)


if __name__ == '__main__':
    run(sys.argv[1], sys.argv[2:])
