#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
VERSION=v1.20260501.0
MOD=www.bamsoftware.com/git/dnstt.git
DIR=/etc/slowdns
SERVICE=server-sldns.service
MODE=${1:---check}
[[ $MODE == --check || $MODE == --apply ]] || { echo 'Usage: bash update-slowdns.sh [--check|--apply]'; exit 2; }
[[ $EUID == 0 && $(uname -m) == x86_64 ]] || { echo 'Requires root and x86_64 Linux'; exit 1; }
for cmd in python3 systemctl ss tar install flock; do command -v "$cmd" >/dev/null || { echo "Missing: $cmd"; exit 1; }; done
exec 9>/run/lock/update-slowdns.lock
flock -n 9 || { echo 'Another updater is running'; exit 1; }
for f in sldns-server sldns-client server.key server.pub; do [[ -f $DIR/$f && ! -L $DIR/$f ]] || { echo "Unexpected file: $DIR/$f"; exit 1; }; done
systemctl is-active --quiet "$SERVICE" || { echo 'Old server is not active'; exit 1; }
# Only accept the known Borneo service layout; do not silently change custom configurations.
unit=$(systemctl show -p ExecStart --value "$SERVICE")
expected='argv[]=/etc/slowdns/sldns-server -udp :5300 -privkey-file /etc/slowdns/server.key '
[[ $unit == *"$expected"* ]] || { echo 'Unexpected server arguments; stop.'; exit 1; }
domain=${unit#*"$expected"}; domain=${domain%% *}
[[ $domain =~ ^[A-Za-z0-9.-]+$ && $unit == *"$expected$domain 127.0.0.1:2269 ;"* ]] || { echo 'Unexpected domain/upstream; stop.'; exit 1; }
work=$(mktemp -d /root/slowdns-build.XXXXXXXX)
changed=0; backup=''; stage=''
cleanup() {
  rc=$?; trap - EXIT; set +e
  if (( changed )); then
    echo 'Upgrade failed or interrupted; restoring previous server.' >&2
    if install -o root -g root -m 0755 "$backup/sldns-server" "$stage" && mv -fT "$stage" "$DIR/sldns-server" && systemctl restart "$SERVICE" && systemctl is-active --quiet "$SERVICE"; then
      echo 'Previous server restored.' >&2
    else
      echo "ROLLBACK FAILED. Backup: $backup" >&2; rc=1
    fi
  fi
  [[ -z $stage ]] || rm -f -- "$stage"
  rm -rf -- "$work"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
# Fetch a current stable Go toolchain into a private temporary directory.
# Verify its SHA-256 against the official Go download metadata.
python3 - "$work" <<'PY'
import hashlib,json,os,re,sys,urllib.request
root=sys.argv[1]
with urllib.request.urlopen('https://go.dev/dl/?mode=json',timeout=30) as r:
    releases=json.load(r)
f=next(f for v in releases if v['stable'] for f in v['files'] if f['os']=='linux' and f['arch']=='amd64' and f['kind']=='archive')
name=f['filename']; assert re.fullmatch(r'go[0-9.]+\.linux-amd64\.tar\.gz',name)
h=hashlib.sha256()
with urllib.request.urlopen('https://go.dev/dl/'+name,timeout=60) as r,open(os.path.join(root,'go.tar.gz'),'wb') as o:
    while True:
        chunk=r.read(1024*1024)
        if not chunk: break
        h.update(chunk); o.write(chunk)
if h.hexdigest()!=f['sha256']: raise SystemExit('Go checksum mismatch')
print('Go checksum verified:',name)
PY
tar -xzf "$work/go.tar.gz" -C "$work"
export GOBIN="$work/bin" GOPATH="$work/gopath" GOCACHE="$work/cache" GOENV=off GOTOOLCHAIN=local CGO_ENABLED=0 GOPROXY=https://proxy.golang.org GOSUMDB=sum.golang.org GOPRIVATE= GONOSUMDB= GONOPROXY= GOFLAGS= GOWORK=off
"$work/go/bin/go" install "$MOD/dnstt-server@$VERSION"
"$work/go/bin/go" version -m "$GOBIN/dnstt-server"
# Exercise the real tunnel with the OLD client, existing keys, and a temporary
# loopback echo endpoint. Production service and ports remain untouched.
python3 - "$GOBIN/dnstt-server" "$DIR" "$domain" <<'PY'
import os,socket,subprocess,sys,threading,time,tempfile
server,root,domain=sys.argv[1:]
def freeport(kind):
    with socket.socket(socket.AF_INET,kind) as s:
        s.bind(('127.0.0.1',0)); return s.getsockname()[1]
with socket.socket() as upstream, tempfile.TemporaryFile() as log:
    upstream.bind(('127.0.0.1',0)); upstream.listen(1); upstream.settimeout(45)
    udp=freeport(socket.SOCK_DGRAM); tcp=freeport(socket.SOCK_STREAM)
    payload=b'Borneo DNSTT compatibility test\n'
    def echo():
        try:
            with upstream.accept()[0] as c:
                c.settimeout(30); data=b''
                while len(data)<len(payload):
                    b=c.recv(4096)
                    if not b: return
                    data+=b
                c.sendall(data)
        except OSError: pass
    threading.Thread(target=echo,daemon=True).start()
    procs=[]
    try:
        procs.append(subprocess.Popen([server,'-udp',f'127.0.0.1:{udp}','-privkey-file',root+'/server.key',domain,f'127.0.0.1:{upstream.getsockname()[1]}'],stdout=log,stderr=log))
        procs.append(subprocess.Popen([root+'/sldns-client','-udp',f'127.0.0.1:{udp}','-pubkey-file',root+'/server.pub',domain,f'127.0.0.1:{tcp}'],stdout=log,stderr=log))
        deadline=time.monotonic()+10
        while True:
            if any(p.poll() is not None for p in procs): raise RuntimeError('Test process exited')
            try: c=socket.create_connection(('127.0.0.1',tcp),timeout=1); break
            except OSError:
                if time.monotonic()>deadline: raise
                time.sleep(.2)
        with c:
            c.settimeout(30); c.sendall(payload); received=b''
            while len(received)<len(payload):
                part=c.recv(4096)
                if not part: break
                received+=part
            if received!=payload: raise RuntimeError('Tunnel echo mismatch')
        print('PASS: existing client and keys work with the new server (local UDP tunnel).')
    except Exception:
        log.seek(0); print(log.read()[-4000:].decode(errors='replace'),file=sys.stderr); raise
    finally:
        for p in procs: p.terminate()
        for p in procs:
            try: p.wait(timeout=3)
            except subprocess.TimeoutExpired: p.kill(); p.wait()
PY
listeners=$(ss -H -ltnp 'sport = :2269')
printf '\nTCP 2269 listener:\n%s\n' "$listeners"
if [[ $MODE == --check ]]; then
  echo 'Check finished. No production files or services changed.'
  echo 'Apply only after confirming TCP 2269 is the intended SSH upstream.'
  exit 0
fi
if [[ -z $listeners || $listeners == *sldns-client* || $listeners == *dnstt-client* ]]; then
  echo 'Unsafe upstream: port 2269 is missing or owned by a DNS tunnel client. No update applied.' >&2; exit 1
fi
# This installation is intended for SSH. Require a real SSH greeting first.
python3 - <<'PY'
import socket
with socket.create_connection(('127.0.0.1',2269),timeout=5) as s:
    s.settimeout(5)
    if not s.recv(256).startswith(b'SSH-'): raise SystemExit('TCP 2269 did not return an SSH greeting. No update applied.')
PY
backup=$(mktemp -d /root/slowdns-backup.XXXXXXXX)
cp -a "$DIR/sldns-server" "$DIR/sldns-client" "$DIR/server.key" "$DIR/server.pub" "$backup/"
systemctl cat "$SERVICE" > "$backup/server-unit.txt"
systemctl cat client-sldns.service > "$backup/client-unit.txt"
chmod 600 "$backup/server.key"
echo "Backup: $backup"
stage=$(mktemp "$DIR/.sldns-server.XXXXXXXX")
install -o root -g root -m 0755 "$GOBIN/dnstt-server" "$stage"
changed=1
mv -fT "$stage" "$DIR/sldns-server"
systemctl restart "$SERVICE"
sleep 3
systemctl is-active --quiet "$SERVICE"
pid=$(systemctl show -p MainPID --value "$SERVICE")
ss -H -lunp 'sport = :5300' | grep -F "pid=$pid," >/dev/null
changed=0
printf 'SUCCESS: server updated to %s. Client, keys, unit files and firewall unchanged.\nBackup: %s\n' "$VERSION" "$backup"
echo 'Test a real external SlowDNS client. Local checks do not prove public DNS connectivity.'
