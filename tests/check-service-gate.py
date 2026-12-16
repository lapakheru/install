"""Test the installer's success gate without running the installer."""
from pathlib import Path
import re
import subprocess

source = (Path(__file__).resolve().parents[1] / "install-borneo").read_text(encoding="utf-8")
match = re.search(r"^validate_install\(\) \{\n.*?^\}", source, re.M | re.S)
assert match is not None
function = match.group()
assert function.count("/usr/local/libexec/borneo-tls validate") == 1
function = function.replace("/usr/local/libexec/borneo-tls validate", "tls_validate")
stubs = r'''
tls_validate() { [[ $inactive != tls ]]; }
print_error() { printf '%s\n' "$*" >&2; }
systemctl() {
    [[ $1 == is-active && $2 == --quiet && $# == 3 ]] || return 2
    [[ $3 != $inactive ]]
}
'''
program = stubs + function + '\ninactive=$1; validate_install\n'
required = ("nginx", "haproxy", "xray", "ssh", "dropbear", "ws", "openvpn-server@server-tcp",
            "openvpn-server@server-udp", "borneo-tls-renew.timer")
for unit in ("", "tls", *required):
    result = subprocess.run(["bash", "-s", "--", unit], input=program, text=True, capture_output=True)
    assert result.returncode == bool(unit), (unit, result.returncode, result.stderr)
    if unit in required:
        assert f"Layanan {unit} tidak aktif" in result.stderr, (unit, result.stderr)
print("PASS: TLS and every required unit gate installer success; inactive unit is named")
