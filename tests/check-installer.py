"""Static integration guard; never executes the installer."""
from pathlib import Path
import re

source = (Path(__file__).resolve().parents[1] / "install-borneo").read_text(encoding="utf-8")
assert not re.search(r"\b\d{6,}:[A-Za-z0-9_-]{20,}\b", source), "hardcoded Telegram token"
assert "acme-install.netlify.app" not in source and "tee /etc/haproxy/hap.pem" not in source
assert "pasang_ssl || instal_gagal" in source and "install_xray || instal_gagal" in source
assert source.index("validate_install || instal_gagal") < source.index("    send_final_report\n")
assert "menu || instal_gagal" in source
assert "KillMode=control-group" in source and "ExecStopPost=/usr/local/libexec/borneo-tls recover" in source
assert "systemctl restart nginx &&" in source and "systemctl restart xray && systemctl restart haproxy" in source
assert re.search(r'^BORNEO_REVISION="[0-9a-f]{40}"$', source, re.M), "Borneo commit not pinned"
assert re.search(r'^BORNEO_TLS_SHA256="[0-9a-f]{64}"$', source, re.M), "TLS helper digest not pinned"
assert "sha256sum --check --status" in source
assert "systemctl is-active --quiet \"$unit\"" in source
print("PASS: pinned assets, ordered restarts, renewal recovery, menu and service gates")
