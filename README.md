# Borneo installer — TLS and credentials

`install-borneo` downloads the TLS helper, menu archive and OpenVPN assets from one pinned `lapakheru/borneo` commit. It verifies the TLS helper's SHA-256 before installation. Review and merge the corresponding Borneo PR first, then this installer after approval. Preserve the pinned Borneo commit in `main` (merge commit), or keep a release tag on that exact commit before deleting the branch after a squash/rebase merge. For a fresh Debian/Ubuntu host use a DNS-only FQDN whose sole `A` target is this host's public IPv4, no `AAAA`, public inbound TCP/80, and outbound HTTPS/DNS (including the preflight resolver 1.1.1.1). DNS must have propagated before issuance. The CA challenge itself confirms public reachability; `ss` only checks for local listeners.

TLS uses official ACME.sh pinned to an upstream commit, Let's Encrypt HTTP-01 standalone and RSA 2048. ACME.sh state is private under `/root/.borneo-tls`. The daily systemd timer checks for renewal; only actual HTTP-01 attempts stop known port-80 listeners. A bounded ACME invocation, an exit trap and systemd `ExecStopPost` restore them on failure or timeout. If HAProxy owns port 80, its other listeners are briefly unavailable during the challenge. Domain changes and renewals share a lock and journal, so a failed deployment cannot schedule renewal for a hostname with no matching certificate. Configuration, menu and required-service failures block the success report. Logs: `journalctl -u borneo-tls-renew.service`. The Xray key is `root:www-data 0640`; HAProxy's combined PEM is `root:root 0600` and replaced by a same-directory rename.

## Runtime credentials

Use environment variables (including those injected by the existing bot launcher) or individual root-owned `0600` files in a root-only `/etc/borneo/secrets` directory. Do not commit these files or pass secrets in command-line arguments.

| Feature | Environment / file |
| --- | --- |
| Telegram progress, final report and SlowDNS notice | `BORNEO_TELEGRAM_PROGRESS_TOKEN` (or legacy `BOT_TOKEN`) / `telegram-progress-token`; still uses `AUTO_CHATID`, `AUTO_MSGID` and `AUTO_NS` from the launcher |
| Telegram admin install notification | `BORNEO_TELEGRAM_NOTIFY_TOKEN` / `telegram-notify-token`; `BORNEO_TELEGRAM_NOTIFY_CHAT_ID` / `telegram-notify-chat-id` |
| IPinfo metadata (optional) | `BORNEO_IPINFO_TOKEN` / `ipinfo-token` |
| Script-managed domain (option 2) | `BORNEO_CF_TOKEN` / `cloudflare-token` (zone-scoped DNS Edit); `BORNEO_CF_ZONE_ID` / `cloudflare-zone-id` |
| Drive backup | `/etc/borneo/secrets/rclone.conf` with a `dr` remote, or the existing root rclone config |
| SMTP | `/etc/borneo/secrets/msmtprc` (prefer `passwordeval`) |

Rotate all previously published credentials at the providers, including Telegram, Cloudflare, IPinfo, Gmail and Google Drive OAuth. The PR removes them from the working tree, not Git history. Fresh OpenVPN/SlowDNS installations generate per-host keys. Existing hosts with shared keys need a planned rotation and regenerated client profiles; the PR does not change any running server.
