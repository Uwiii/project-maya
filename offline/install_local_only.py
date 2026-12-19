"""Install, check or remove Maya's local-only mode in the Python environment that runs this script.

    .venv\\Scripts\\python.exe offline\\install_local_only.py            install (write the .pth) and check
    .venv\\Scripts\\python.exe offline\\install_local_only.py --check    check only
    .venv\\Scripts\\python.exe offline\\install_local_only.py --remove   remove the .pth

The .pth file holds one line that loads offline/maya_local_only.py by its absolute path and calls install(), so every
later Python process of this environment starts in local-only mode.  If the checkout moves, run this again.

Standard library only.
"""

from __future__ import annotations

import argparse
import subprocess
import sys
import sysconfig
from pathlib import Path

PTH_NAME = "maya-local-only.pth"
MODULE = Path(__file__).resolve().with_name("maya_local_only.py")

#: Run in a fresh interpreter of the same environment, so the .pth is what installs the guard.
PROBE = r"""
import socket, subprocess, sys
fails = []
if not getattr(socket, "_maya_local_only", False):
    fails.append("the guard is not loaded at start-up")
try:
    socket.getaddrinfo("example.com", 443)
    fails.append("a name lookup of example.com was allowed")
except OSError as e:
    if "local-only" not in str(e):
        fails.append(f"the lookup failed for another reason: {e}")
try:
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.settimeout(2)
    s.connect(("1.1.1.1", 443))
    fails.append("a connection to 1.1.1.1 was allowed")
except OSError as e:
    if "local-only" not in str(e):
        fails.append(f"the connection failed for another reason: {e}")
for cmd in (["curl", "https://example.com"], [sys.executable, "-m", "pip", "install", "x"]):
    try:
        subprocess.Popen(cmd).kill()
        fails.append("this command was allowed: " + " ".join(cmd))
    except OSError as e:
        if "local-only" not in str(e):
            fails.append(f"{cmd[0]} failed for another reason: {e}")
srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
srv.bind(("127.0.0.1", 0))
srv.listen(1)
c = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
c.connect(srv.getsockname())
c.close(); srv.close()
print("\n".join(fails) if fails else "OK")
sys.exit(1 if fails else 0)
"""


def site_packages() -> Path:
    return Path(sysconfig.get_paths()["purelib"])


def pth_line() -> str:
    path = str(MODULE).replace("\\", "\\\\")
    return ("import importlib.util as _u; _s = _u.spec_from_file_location('maya_local_only', '" + path + "'); "
            "_m = _u.module_from_spec(_s); _s.loader.exec_module(_m); _m.install()\n")


def check() -> int:
    r = subprocess.run([sys.executable, "-c", PROBE], capture_output=True, text=True)
    out = (r.stdout + r.stderr).strip()
    if r.returncode == 0:
        print("local-only mode works: lookups, outgoing connections, curl and pip from an index are refused; "
              "loopback connections are allowed")
    else:
        print("local-only mode check FAILED:\n" + out)
    return r.returncode


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--check", action="store_true", help="only check the installed guard")
    ap.add_argument("--remove", action="store_true", help="remove the .pth file")
    a = ap.parse_args()
    if sys.prefix == sys.base_prefix:
        print("run this with the Python of Maya's virtual environment (.venv\\Scripts\\python.exe), not a system Python")
        return 2
    pth = site_packages() / PTH_NAME
    if a.remove:
        if pth.exists():
            pth.unlink()
            print(f"removed {pth}")
        else:
            print(f"not installed ({pth} does not exist)")
        return 0
    if not a.check:
        if not MODULE.is_file():
            print(f"{MODULE} is missing")
            return 2
        pth.write_text(pth_line(), encoding="utf-8")
        print(f"wrote {pth}\n  -> {MODULE}")
    return check()


if __name__ == "__main__":
    sys.exit(main())
