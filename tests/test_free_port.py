import socket
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "scripts"))
import free_port  # noqa: E402


def test_a_port_something_listens_on_is_not_usable():
    with socket.socket() as busy:
        busy.bind(("127.0.0.1", 0))
        busy.listen()
        assert not free_port.usable(busy.getsockname()[1])


def test_a_closed_port_is_usable():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    assert free_port.usable(port)


def test_first_usable_skips_unusable_ports(monkeypatch):
    monkeypatch.setattr(free_port, "usable", lambda p: p == 8003)
    assert free_port.first_usable() == 8003


def test_none_usable(monkeypatch):
    monkeypatch.setattr(free_port, "usable", lambda p: False)
    assert free_port.first_usable() is None
