"""Local-only mode for Project Maya: nothing Maya's Python runs reaches beyond this computer.

offline/install_local_only.py writes a one-line .pth file into the site-packages of Maya's .venv.  Python reads it at
start-up, before any of Maya's own code, so every Python process of that environment (maya.py, the server, the pack
tools, pip itself) runs `install()` first.

* Sockets: a name lookup or a connection to anything but a loopback or unspecified address (127.0.0.1, ::1,
  localhost, 0.0.0.0) raises NetworkRefused, an OSError, so Maya's code takes its "offline" path (the update check
  says GitHub was not reached, a picture URL in a request is refused).  Serving the API and the dashboard on this
  computer or on the LAN stays allowed: accepting a connection is not a lookup or an outgoing connection.
* Proxies are turned off first: a proxy on 127.0.0.1 would otherwise carry a request out under a loopback address.
* Programs: subprocess refuses the programs that download by themselves (curl, winget, ...), git's network
  subcommands (fetch, pull, clone, ...) and pip without --no-index.  git's local commands (log, rev-parse) still run.
* MAYA_UPDATE_CHECK=0: the dashboard does not ask GitHub for a newer release.

Standard library only: the .pth line loads this file by its path, before anything else is importable.
The engines this offline build makes (maya.exe, maya-nemochonk.exe, maya-vision.exe) have no socket code at all: they
talk to serve/server.py over pipes.  Only maya-ds4 (DeepSeek, not built by offline/build-maya-hip.bat) opens TCP
connections, for its multi-PC pool, and only to the hosts it is given.
"""

from __future__ import annotations

import ipaddress
import os
import socket
import subprocess
from pathlib import Path

#: Programs that fetch from the network by themselves.
NETWORK_TOOLS = ("winget", "curl", "wget", "bitsadmin", "invoke-webrequest", "uv", "hf", "huggingface-cli")
#: git subcommands that talk to a remote.
GIT_NETWORK = ("fetch", "pull", "clone", "ls-remote", "push", "submodule", "remote")
_LOCAL_NAMES = ("localhost", "localhost.", "")
_ENV = {"NO_PROXY": "*", "no_proxy": "*", "HTTP_PROXY": "", "HTTPS_PROXY": "", "ALL_PROXY": "",
        "http_proxy": "", "https_proxy": "", "all_proxy": "", "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1",
        "HF_HUB_DISABLE_TELEMETRY": "1", "PIP_NO_INDEX": "1", "PIP_DISABLE_PIP_VERSION_CHECK": "1",
        "MAYA_UPDATE_CHECK": "0"}


class NetworkRefused(ConnectionRefusedError):
    """A lookup, a connection or a program that would leave this computer."""

    def __init__(self, target) -> None:
        super().__init__(f"local-only mode: Maya does not reach {target}")
        self.target = target


def is_local(host) -> bool:
    """True for a name or address that means this computer (or an unspecified bind address)."""
    if host is None:
        return True
    text = (host.decode("ascii", "replace") if isinstance(host, (bytes, bytearray)) else str(host)).strip("[]").lower()
    if text in _LOCAL_NAMES:
        return True
    try:
        ip = ipaddress.ip_address(text.split("%", 1)[0])
    except ValueError:
        return False
    return ip.is_loopback or ip.is_unspecified


def _host(address):
    return address[0] if isinstance(address, tuple) and address else None


def _program(args) -> list[str]:
    if isinstance(args, (str, bytes)):
        return str(args).split()
    return [str(a) for a in args]


def check_command(args) -> None:
    """Raise NetworkRefused for a command line that would download something."""
    argv = _program(args)
    if not argv:
        return
    name = Path(argv[0].strip('"')).name.lower()
    for suffix in (".exe", ".cmd", ".bat"):
        if name.endswith(suffix):
            name = name[: -len(suffix)]
    if name in NETWORK_TOOLS:
        raise NetworkRefused(f"the network through {name}")
    rest = [a.lower() for a in argv[1:]]
    if name == "git" and any(a in GIT_NETWORK for a in rest):
        raise NetworkRefused("the network through git " + " ".join(argv[1:3]))
    if name.startswith("python") and "pip" in rest and "install" in rest and "--no-index" not in rest:
        raise NetworkRefused("PyPI through pip install (local wheels only: pip install --no-index --find-links ...)")


def install() -> None:
    """Wrap the socket layer and subprocess of this Python process (idempotent)."""
    if getattr(socket, "_maya_local_only", False):
        return
    os.environ.update(_ENV)
    real_gai, real_ghbn, real_ghbn_ex = socket.getaddrinfo, socket.gethostbyname, socket.gethostbyname_ex
    real_connect, real_connect_ex = socket.socket.connect, socket.socket.connect_ex
    real_popen_init = subprocess.Popen.__init__

    def getaddrinfo(host, *a, **k):
        if not is_local(host):
            raise NetworkRefused(host)
        return real_gai(host, *a, **k)

    def gethostbyname(host):
        if not is_local(host):
            raise NetworkRefused(host)
        return real_ghbn(host)

    def gethostbyname_ex(host):
        if not is_local(host):
            raise NetworkRefused(host)
        return real_ghbn_ex(host)

    def connect(self, address):
        if self.family in (socket.AF_INET, socket.AF_INET6) and not is_local(_host(address)):
            raise NetworkRefused(address)
        return real_connect(self, address)

    def connect_ex(self, address):
        if self.family in (socket.AF_INET, socket.AF_INET6) and not is_local(_host(address)):
            raise NetworkRefused(address)
        return real_connect_ex(self, address)

    def popen_init(self, args, *a, **k):
        check_command(args)
        return real_popen_init(self, args, *a, **k)

    socket.getaddrinfo, socket.gethostbyname, socket.gethostbyname_ex = getaddrinfo, gethostbyname, gethostbyname_ex
    socket.socket.connect, socket.socket.connect_ex = connect, connect_ex
    subprocess.Popen.__init__ = popen_init
    socket._maya_local_only = True
