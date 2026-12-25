"""NET-CLIENT: python3 -B graders/client.py CLIENT"""
import errno
import socket
import subprocess
import sys

from progress import expect, frame


WIRE = frame(b'A\x00\xff')


def exchange(client, reply, expected):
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
                    # None leaves the peer open but silent. The client must time out
                    # on its own before our watchdog, not mistake EOF for silence.
                    if reply is not None:
                        peer.sendall(reply)
                    output, errors = child.communicate(timeout=4)
            finally:
                if child.poll() is None:
                    child.kill()
                    child.wait()
        actual = child.returncode, output, errors
        if actual != expected:
            raise AssertionError(f'reply={reply!r}: expected {expected!r}, got {actual!r}')


def refused(client):
    # A bound socket that never listened can time out instead of refusing.
    with socket.socket() as listener:
        listener.bind(('127.0.0.1', 0))
        listener.listen(1)
        port = listener.getsockname()[1]
    result = subprocess.run([client], input=f'{port}\n'.encode(),
                            capture_output=True, timeout=4)
    # Either connect itself or the later completion check can see refusal.
    error = errno.ECONNREFUSED
    messages = (
        f'Cannot connect to loopback port {port} (errno {error})\n'.encode(),
        f'Loopback connection failed (errno {error})\n'.encode(),
    )
    if result.returncode != 1 or result.stdout not in messages or result.stderr:
        raise AssertionError(f'expected connection refusal: {result!r}')


if __name__ == '__main__':
    client = sys.argv[1]
    exchange(client, WIRE, (0, b'Echo matched\n', b''))
    exchange(client, WIRE[:-1] + b'\xfe', (1, b'Wrong echo\n', b''))
    exchange(client, None, (1, b'Socket timed out\n', b''))
    refused(client)
    print('NET-CLIENT passed')
