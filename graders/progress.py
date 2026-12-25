"""NET-PROGRESS: python3 graders/progress.py PORT against a disposable loopback echo server."""
import argparse
import socket
import time


def frame(payload):
    return len(payload).to_bytes(2, 'big') + payload


def expect(peer, wire, stage):
    # Use one deadline, even if the reply arrives a byte at a time.
    deadline = time.monotonic() + 3
    received = bytearray()
    while len(received) < len(wire):
        left = deadline - time.monotonic()
        if left <= 0:
            raise TimeoutError(stage)
        peer.settimeout(left)
        try:
            chunk = peer.recv(len(wire) - len(received))
        except TimeoutError as error:
            raise TimeoutError(stage) from error
        if not chunk:
            raise AssertionError(f'{stage}: premature EOF')
        received.extend(chunk)
    if received != wire:
        raise AssertionError(f'{stage}: wrong echo bytes')


def check(port):
    endpoint = ('127.0.0.1', port)
    with socket.create_connection(endpoint, timeout=3) as first:
        warm = frame(b'first')
        first.sendall(warm)
        expect(first, warm, 'initial exchange')
        stalled = frame(b'partial\x00\xff')
        first.sendall(stalled[:-2])
        with socket.create_connection(endpoint, timeout=3) as second:
            pair = frame(b'other\xff') + frame(b'\x00again')
            second.sendall(pair)
            expect(second, pair, 'second client while first frame incomplete')
        first.sendall(stalled[-2:])
        expect(first, stalled, 'resume first client')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('port', type=int)
    check(parser.parse_args().port)
    print('NET-PROGRESS passed')
