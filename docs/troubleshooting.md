# Troubleshooting write-up

Two faults were caused on purpose on 18 December 2026 and then diagnosed. Both
made the site unusable, but the symptoms point to different layers.

The method was the same each time: look at the symptom, check each part of the
request's path from the outside in, find the cause, fix it, and test again.

## Fault 1: the app was stopped

**How it was broken:** `sudo systemctl stop webapp`

| Step | Command | Result | What it tells us |
|---|---|---|---|
| 1 | `curl -k https://192.168.56.10/health` (laptop) | `HTTP 502` | nginx answered, but got nothing from the app |
| 2 | `ping 192.168.56.10` (laptop) | Reply received | The server and network are fine |
| 3 | `systemctl is-active nginx webapp` | `active`, `inactive` | **The app is not running** |
| 4 | `sudo tail -n 1 /var/log/nginx/error.log` | `connect() failed (111: Connection refused) while connecting to upstream` | Confirms nginx could not reach port 8000 |
| 5 | `sudo ss -tlnp` | 443 is listed, 8000 is missing | Nothing is listening on the app's port |
| 6 | `sudo journalctl -u webapp -n 3` | `Stopped webapp.service` | It was stopped on purpose; it did not crash |

**Fix:** `sudo systemctl start webapp`

**Proof:** `curl` returned `{"status":"ok",...}` with `HTTP 200`.

systemd did not restart the app because `Restart=always` ignores a deliberate
`systemctl stop`. When the process was killed with `kill -9` instead, systemd
started it again by itself.

## Fault 2: the firewall blocked HTTPS

**How it was broken:** `sudo ufw deny 443/tcp`

| Step | Command | Result | What it tells us |
|---|---|---|---|
| 1 | `curl -k -m 8 https://192.168.56.10/health` (laptop) | No reply; timed out after 8 seconds | Packets are being dropped, not refused |
| 2 | `curl -I http://192.168.56.10/health` (laptop) | `301` | The server and nginx are reachable on port 80 |
| 3 | `systemctl is-active nginx webapp` | `active`, `active` | Both services are running |
| 4 | `sudo ss -tlnp` | 443 is listed | nginx is listening on the right port |
| 5 | `curl -k https://127.0.0.1/health` (on the server) | `{"status":"ok",...}` | It works from inside, so the block is in between |
| 6 | `sudo ufw status` | `443/tcp DENY` | **The firewall is the cause** |

**Fix:** `sudo ufw allow 443/tcp`

**Proof:** `curl` from the laptop returned `HTTP 200` again.

## Quick guide

| Symptom | Likely cause | First check |
|---|---|---|
| `502 Bad Gateway` | The app is down | `systemctl status webapp` |
| Connection times out | A firewall, or the server is off | `sudo ufw status`, `ping` |
| Connection refused | Nothing is listening on that port | `sudo ss -tlnp` |
| Name not found | DNS | `dig <name>` |
