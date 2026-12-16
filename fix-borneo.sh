#!/bin/bash
set -euo pipefail
export LC_ALL=C

CERT=/etc/xray/xray.crt
KEY=/etc/xray/xray.key
PEM=/etc/haproxy/hap.pem
ACME=/root/.acme.sh/acme.sh
BACKUP=$(mktemp -d /root/backup-ssl-XXXXXXXX)
chmod 700 "$BACKUP"

echo '===== BORNEO SSH STORE - FIX SSL ====='
for FILE in "$CERT" "$KEY" "$PEM"; do
    if [ -f "$FILE" ]; then cp -a "$FILE" "$BACKUP/"; fi
done

DOMAIN=$(cat /etc/xray/domain 2>/dev/null || true)
if [ -z "$DOMAIN" ]; then read -rp 'Masukkan domain VPS: ' DOMAIN; fi
if ! [[ $DOMAIN =~ ^[A-Za-z0-9][A-Za-z0-9.-]*\.[A-Za-z]{2,}$ ]]; then
    echo 'ERROR: Domain tidak valid.'; exit 1
fi
printf 'Domain: %s\n' "$DOMAIN"

valid_ssl() {
    local a b host
    [ -s "$CERT" ] && [ -s "$KEY" ] || return 1
    openssl x509 -in "$CERT" -noout -checkend 86400 || return 1
    host=$(openssl x509 -in "$CERT" -noout -checkhost "$DOMAIN") || return 1
    [[ $host == *'does match certificate'* ]] || return 1
    a=$(openssl x509 -in "$CERT" -pubkey -noout) || return 1
    b=$(openssl pkey -in "$KEY" -pubout) || return 1
    [ "$a" = "$b" ]
}

if valid_ssl; then
    echo 'SSL masih valid. Menggunakan sertifikat lama.'
else
    echo 'Memperbaiki sertifikat SSL...'
    if [ ! -x "$ACME" ]; then echo 'ERROR: ACME.sh tidak ditemukan.'; exit 1; fi
    if [ -n "$(ss -H -ltn 'sport = :80')" ]; then
        echo 'ERROR: Port 80 sedang digunakan.'; exit 1
    fi
    if ! command -v socat >/dev/null; then
        apt update
        apt install -y socat
    fi
    RC=0
    "$ACME" --issue --standalone -d "$DOMAIN" --server letsencrypt --keylength 2048 || RC=$?
    if [ "$RC" -ne 0 ] && [ "$RC" -ne 2 ]; then
        echo 'ERROR: Penerbitan SSL gagal.'; exit 1
    fi
    "$ACME" --install-cert -d "$DOMAIN" --key-file "$KEY" --fullchain-file "$CERT"
    valid_ssl || { echo 'ERROR: Sertifikat tidak valid.'; exit 1; }
fi

chown root:root "$CERT"
chmod 644 "$CERT"
chown root:www-data "$KEY"
chmod 640 "$KEY"

umask 077
TMP=$(mktemp /etc/haproxy/hap.pem.XXXXXX)
trap 'rm -f "$TMP"' EXIT
cat "$CERT" "$KEY" > "$TMP"
chmod 600 "$TMP"
mv -f "$TMP" "$PEM"

nginx -t
haproxy -c -f /etc/haproxy/haproxy.cfg
systemctl reset-failed nginx haproxy
systemctl enable nginx haproxy
systemctl reload-or-restart nginx
systemctl reload-or-restart haproxy
systemctl is-active nginx
systemctl is-active haproxy
printf '\nFIX NGINX & HAPROXY BERHASIL\nBackup: %s\n' "$BACKUP"
openssl x509 -in "$CERT" -noout -dates
