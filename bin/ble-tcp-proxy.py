#!/usr/bin/env python3
"""Lightweight TCP (127.0.0.1:port) <-> AF_UNIX proxy for zwift-bootstrap-ble."""
import os
import signal
import socket
import sys
import threading


def forward(src: socket.socket, dst: socket.socket) -> None:
    try:
        while True:
            data = src.recv(65536)
            if not data:
                break
            dst.sendall(data)
    except OSError:
        pass
    finally:
        for sock in (src, dst):
            try:
                sock.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
            try:
                sock.close()
            except OSError:
                pass


def handle_client(client: socket.socket, unix_path: str) -> None:
    try:
        client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
    except OSError:
        pass
    upstream = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        upstream.connect(unix_path)
    except OSError:
        client.close()
        upstream.close()
        return
    threading.Thread(target=forward, args=(client, upstream), daemon=True).start()
    threading.Thread(target=forward, args=(upstream, client), daemon=True).start()


def main() -> None:
    if len(sys.argv) != 3:
        print(f"Usage: {sys.argv[0]} <port> <unix_socket>", file=sys.stderr)
        sys.exit(2)
    port = int(sys.argv[1])
    unix_path = sys.argv[2]

    srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    srv.bind(("127.0.0.1", port))
    srv.listen(4)

    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))

    while True:
        client, _ = srv.accept()
        threading.Thread(target=handle_client, args=(client, unix_path), daemon=True).start()


if __name__ == "__main__":
    main()
