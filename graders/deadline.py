"""NET-DEADLINE: python3 -B graders/deadline.py CLIENT"""
import socket
import subprocess
import sys
import time

from client import WIRE, expect


def paced(client, gap, expected):
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        listener.listen(1)
        listener.settimeout(3)
        port = listener.getsockname()[1]
        with subprocess.Popen([client], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE) as child:
            try:
                child.stdin.write(f'{port}\n'.encode())
                child.stdin.flush()
                peer, _ = listener.accept()
                with peer:
                    expect(peer, WIRE, 'client request')
                    start = time.monotonic()
                    for index, byte in enumerate(WIRE):
                        # Notice exit during a gap instead of sleeping past it.
                        if index:
                            try:
                                child.wait(timeout=gap)
                                if expected[0] == 0:
                                    raise AssertionError('client exited before the complete fast reply')
                                break
                            except subprocess.TimeoutExpired:
                                pass
                        peer.sendall(bytes([byte]))
                    # Keep the socket open: EOF must not end a stalled attempt.
                    out, err = child.communicate(timeout=1)
                    elapsed = time.monotonic() - start
            finally:
                if child.poll() is None:
                    child.kill()
                    child.wait()
    actual = child.returncode, out, err
    if actual != expected:
        raise AssertionError(f'gap {gap}s after {elapsed:.3f}s: expected {expected!r}, got {actual!r}')
    if gap == 0.75 and not 1.7 <= elapsed <= 2.6:
        raise AssertionError(f'expected two-second deadline, observed {elapsed:.3f}s after request')


if __name__ == '__main__':
    paced(sys.argv[1], 0.30, (0, b'Echo matched\n', b''))
    paced(sys.argv[1], 0.75, (1, b'Socket timed out\n', b''))
    print('NET-DEADLINE passed')
