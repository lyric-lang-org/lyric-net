"""NET-FRAMING: echo complete frames only, including before a truncated tail."""
import argparse
import socket

from progress import expect, frame


def check(port):
    complete = frame(b'keep\x00\xff') + frame(b'')
    for stage, tail in [('header', b'\x00'), ('body', frame(b'partial')[:-1])]:
        with socket.create_connection(('127.0.0.1', port), timeout=3) as peer:
            peer.sendall(complete + tail)
            # End input, but continue to read: silence alone is not success.
            peer.shutdown(socket.SHUT_WR)
            expect(peer, complete, 'complete frames before truncated ' + stage)
            peer.settimeout(3)
            if peer.recv(1):
                raise AssertionError('echoed incomplete ' + stage)


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('port', type=int)
    check(parser.parse_args().port)
    print('NET-FRAMING passed')
