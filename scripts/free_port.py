"""Print the first port from 8000 up that the app can listen on.

start.bat / start.command use this instead of assuming 8000: another program may
already hold it, and on Windows, Hyper-V, WSL and Docker reserve whole port
ranges that refuse a bind even though nothing is listening there.
"""
from __future__ import annotations

import socket
import sys

FIRST_PORT, LAST_PORT = 8000, 8099


def usable(port: int, host: str = "127.0.0.1") -> bool:
    """True if nothing answers on the port and it can be bound."""
    try:
        with socket.socket() as s:
            s.bind((host, port))
    except OSError:
        return False
    # Windows can allow a bind beside a program listening on all interfaces, so
    # also check that nothing answers. A short timeout: Windows takes ~2s to
    # report a refused connection on localhost.
    with socket.socket() as s:
        s.settimeout(0.3)
        return s.connect_ex((host, port)) != 0


def first_usable(start: int = FIRST_PORT, stop: int = LAST_PORT) -> int | None:
    return next((p for p in range(start, stop + 1) if usable(p)), None)


def main() -> int:
    port = first_usable()
    if port is not None:
        print(port)
    return 0 if port else 1


if __name__ == "__main__":
    sys.exit(main())
