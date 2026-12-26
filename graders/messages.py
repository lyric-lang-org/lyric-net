"""NET-MESSAGES: one connection, independent send budgets, fail closed."""
import select
import socket
import subprocess
import sys
import time

from progress import expect


def report(child, wanted, end):
    # Unbuffered stdout pipe: even a partial diagnostic has a deadline.
    for byte in wanted:
        left = end - time.monotonic()
        if left <= 0 or not select.select([child.stdout], [], [], left)[0]:
            raise TimeoutError(f'waiting for {wanted!r}')
        if child.stdout.read(1) != bytes([byte]):
            raise AssertionError(f'wrong sender response; expected {wanted!r}')


def check(peer, child):
    for command in (b'A', b'B'):
        child.stdin.write(command)
        expect(peer, b'\0\0\0\x03' + command + b'\0\xff', 'small message')
        report(child, b'Sent\n', time.monotonic() + 3)
        if command == b'A':
            time.sleep(1.5)  # Longer than the one-second send budget.

    # No reads until the sender has reported its own timeout.
    start = time.monotonic()
    child.stdin.write(b'L')
    report(child, b'Send timed out\n', start + 3)
    if time.monotonic() - start < 0.85:
        raise AssertionError('gave up before the send deadline')
    size = 16 * 1024 * 1024
    expect(peer, size.to_bytes(4, 'big'), 'large header')
    total = 0
    end = time.monotonic() + 8
    while True:
        left = end - time.monotonic()
        if left <= 0:
            raise TimeoutError('waiting for EOF on abandoned frame')
        peer.settimeout(left)
        part = peer.recv(65536)
        if not part:
            break
        total += len(part)
        if total >= size or part != bytes(len(part)):
            raise AssertionError('expected an incomplete zero payload')
    if not total or child.poll() is not None:
        raise AssertionError('need a partial payload and EOF before process exit')
    out, err = child.communicate(b'Q', timeout=3)
    if (child.returncode, out, err) != (1, b'', b''):
        raise AssertionError((child.returncode, out, err))


def run(sender):
    with socket.socket() as listener:
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 32768)
        listener.bind(('127.0.0.1', 0))
        listener.listen(1)
        listener.settimeout(4)
        with subprocess.Popen([sender], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                              stderr=subprocess.PIPE, bufsize=0) as child:
            try:
                child.stdin.write(f'{listener.getsockname()[1]}\n'.encode())
                peer, _ = listener.accept()
                with peer:
                    check(peer, child)
            finally:
                if child.poll() is None:
                    child.kill()
                    child.wait()


if __name__ == '__main__':
    run(sys.argv[1])
    print('NET-MESSAGES passed')
