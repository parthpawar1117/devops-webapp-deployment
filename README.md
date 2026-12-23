# DevOps Web App Deployment

This project takes a small Python web app and puts it on an Ubuntu server the
way a real team would. One script, `setup.sh`, turns an empty server into a
working one that is:

- **Reliable:** the app starts at boot and restarts if it crashes
- **Secure:** SSH accepts keys only, a firewall allows three ports, and the site uses HTTPS
- **Monitored:** a health check runs every 5 minutes and logs warnings

On a fresh Ubuntu 24.04 virtual machine, `setup.sh` finished in about 7 minutes
(411 seconds on 21 December 2026, about 5 of them downloading packages).

## Checklist for the examiner

Each row says where the work is and how to check it. The results are from the
server on 23 December 2026.

| Rubric item | Where it is | How to check it | Result |
|---|---|---|---|
| **Server setup and deployment (8)** | | | |
| App works behind nginx | [`config/nginx-webapp.conf`](config/nginx-webapp.conf) | `curl --cacert /etc/ssl/certs/webapp.crt https://127.0.0.1/health` | `{"status":"ok",...}` |
| App runs in the background | [`config/webapp.service`](config/webapp.service) | `systemctl is-enabled webapp` | `enabled`, and `active (running)` |
| App runs as its own user | [`scripts/setup.sh`](scripts/setup.sh) `create_service_user` | `ps -o user,cmd -C gunicorn` | every gunicorn process runs as `webapp` |
| Correct permissions | `create_directories`, `install_app` | `sudo -u webapp touch /opt/devops-webapp/app/x` | `Permission denied` |
| Settings in config files | [`config/webapp.env.example`](config/webapp.env.example) | `ls -l /etc/devops-webapp` | `root:webapp`, mode `640` |
| **Networking and security (7)** | | | |
| SSH: keys only, no root | [`config/sshd-hardening.conf`](config/sshd-hardening.conf) | `sudo sshd -T \| grep -E 'password\|root'` | `passwordauthentication no`, `permitrootlogin no` |
| Firewall: SSH, HTTP, HTTPS only | `configure_firewall` | `sudo ufw status verbose` | default deny incoming; allows 22, 80, 443 |
| App port hidden | `GUNICORN_CMD_ARGS` in the env file | `sudo ss -tlnp` | 8000 listens on `127.0.0.1` only |
| HTTP goes to HTTPS | [`config/nginx-webapp.conf`](config/nginx-webapp.conf) | `curl -I http://127.0.0.1` | `301 Moved Permanently` |
| Troubleshooting approach | [`docs/troubleshooting.md`](docs/troubleshooting.md) | read the two faults | 502 (app stopped) and timeout (port blocked), both found and fixed |
| **Automation and scripting (10)** | | | |
| Health check with limits and timestamps | [`scripts/healthcheck.sh`](scripts/healthcheck.sh) | `sudo tail /var/log/devops-webapp/health.log` | one line per check, with time and `OK` or `WARN` |
| Runs on a schedule | [`config/webapp-healthcheck.timer`](config/webapp-healthcheck.timer) | `systemctl list-timers webapp-healthcheck.timer` | every 5 minutes |
| `setup.sh` rebuilds the server | [`scripts/setup.sh`](scripts/setup.sh) | run it on a fresh VM | exit code 0 in 411 s; still working after a reboot |
| Error handling | [Error handling](#how-the-scripts-handle-errors) below | see the section | stops on the first error and names the line |
| Tests | [`app/tests`](app/tests), [`tests/test_healthcheck.sh`](tests/test_healthcheck.sh) | [Run the tests](#run-the-tests) | 5 app tests and 10 health check tests pass |
| **Git workflow (10)** | | | |
| Commits, branches, PRs | [Git workflow](#git-workflow) below | `git log --oneline --graph` | 21 commits (14 changes and 7 merges) on 6 branches, merged through 6 PRs |
| Conflict resolution | [`docs/merge-conflict.md`](docs/merge-conflict.md) | PR #5 | conflict in `setup.sh` resolved by keeping both features |
| Tag | [Release v1.0](https://github.com/parthpawar1117/devops-webapp-deployment/releases/tag/v1.0) | `git tag` | `v1.0` |
| **Documentation (5)** | this README and [`docs/`](docs) | | |

## Architecture

```mermaid
flowchart LR
    visitor([Visitor]) -->|"HTTP 80 / HTTPS 443"| fw
    admin([Admin]) -->|"SSH 22, key only"| fw
    subgraph server [Ubuntu 24.04 server]
        fw[Firewall: ufw] --> nginx[nginx reverse proxy]
        fw --> ssh[SSH]
        nginx -->|"127.0.0.1:8000"| app[gunicorn + Flask app<br>user: webapp]
        timer[systemd timer<br>every 5 minutes] --> check[healthcheck.sh]
        check -->|/health| nginx
        check --> log[(health.log)]
    end
```

| Part | Job |
|---|---|
| **ufw** | Firewall. Lets in only ports 22, 80 and 443 |
| **nginx** | Receives every visitor, handles HTTPS, and passes requests to the app |
| **gunicorn** | Runs the Flask app with 2 workers. Listens on `127.0.0.1`, so outsiders cannot reach it directly |
| **systemd** | Starts the app at boot, restarts it 3 seconds after a crash, and runs the health check |
| **webapp user** | Runs the app. It cannot log in or change the app's files |

## Set up a server

You need an Ubuntu 24.04 server, a normal user with `sudo`, and that user's SSH
public key in `~/.ssh/authorized_keys`. The script turns password login off, so
it stops if it finds no key.

```bash
git clone https://github.com/parthpawar1117/devops-webapp-deployment.git
cd devops-webapp-deployment
sudo ./scripts/setup.sh
```

You should see `Setup finished successfully` at the end. Running the script
again is safe: it updates the app and keeps your settings.

Then open `https://<server-ip>/`. The browser shows a warning because the
certificate is self-signed. The connection is still encrypted. A public site
would use a certificate from a trusted provider such as Let's Encrypt, which
needs a domain name.

### What setup.sh does, in order

| Step | What it does |
|---|---|
| `check_requirements` | Stops unless it runs as root on Ubuntu |
| `install_packages` | Installs nginx, Python, ufw, openssl, logrotate and network tools |
| `create_service_user` | Creates `webapp`: a system user with no home folder and no login shell |
| `create_directories` | Creates the app and settings folders, owned by root, readable by `webapp` |
| `install_app` | Copies the app, creates a Python virtual environment, copies the settings once |
| `start_app` | Installs the systemd service, enables it at boot, and starts it |
| `create_certificate` | Creates a self-signed certificate for the server's addresses |
| `configure_nginx` | Installs the site, tests the config with `nginx -t`, and reloads |
| `secure_ssh` | Turns off passwords and root login, after checking that a key exists |
| `configure_firewall` | Denies all incoming traffic except ports 22, 80 and 443 |
| `install_monitoring` | Installs the health check, its 5-minute timer, and log rotation |
| `verify` | Calls `/health` through nginx and fails if it does not answer |

## Users and permissions

| Path | Owner | Mode | Why |
|---|---|---|---|
| `/opt/devops-webapp`, `app/`, `bin/` | `root:webapp` | `750` | The app can read and run its code but cannot change it |
| `/etc/devops-webapp/*.env` | `root:webapp` | `640` | The app can read its settings; other users cannot |
| `/etc/ssl/private/webapp.key` | `root:root` | `600` | Only root can read the private key |
| `/var/log/devops-webapp` | `webapp:webapp` | `750` | The only place the health check is allowed to write |

| User | Can log in | Used for |
|---|---|---|
| `devops` | Yes, with an SSH key only | Administration, through `sudo` |
| `webapp` | No (`/usr/sbin/nologin`) | Running the app and the health check |
| `root` | No, over SSH | Nothing directly |

If the app were ever taken over, the attacker would be the `webapp` user. The
systemd settings `NoNewPrivileges`, `ProtectSystem=strict`, `ProtectHome` and
`PrivateTmp` limit it further.

## Security

- **SSH** ([`config/sshd-hardening.conf`](config/sshd-hardening.conf)):
  `PubkeyAuthentication yes`, `PasswordAuthentication no`,
  `KbdInteractiveAuthentication no`, `PermitRootLogin no`. The file is named
  `00-...` because SSH uses the first value it finds. Logging in without a key,
  or as root, gives `Permission denied (publickey)`.
- **Firewall:** `ufw default deny incoming`, then allow `22/tcp`, `80/tcp` and
  `443/tcp`. Port 22 is allowed before the firewall is turned on, so the
  current SSH session is never cut off.
- **HTTPS:** TLS 1.2 and 1.3 only. Port 80 answers every request with a 301
  redirect to HTTPS. `server_tokens off` hides the nginx version.

## Check that it works

Run these on the server:

```bash
systemctl status webapp nginx             # are both running?
curl -k https://127.0.0.1/health          # {"status":"ok",...}
sudo ss -tlnp                             # which ports are open?
sudo ufw status                           # what does the firewall allow?
sudo tail /var/log/devops-webapp/health.log
```

From another computer: `ping <server-ip>`, `curl -kI https://<server-ip>/`,
and `dig github.com` on the server to check DNS.

## Troubleshooting approach

Start from the symptom, then check each part of the request's path from the
outside in: network (`ping`), firewall (`ufw status`), listening ports
(`ss -tlnp`), services (`systemctl`), then logs (`journalctl`, nginx
`error.log`). Fix the cause and test again.

| Fault caused on purpose | What a visitor saw | Cause found with | Fix |
|---|---|---|---|
| `sudo systemctl stop webapp` | `502 Bad Gateway` | `systemctl is-active`, nginx error log | `sudo systemctl start webapp` |
| `sudo ufw deny 443/tcp` | Timed out | `curl` worked on the server, `ufw status` showed `DENY` | `sudo ufw allow 443/tcp` |

The app was also killed with `kill -9`; systemd started it again by itself.
Details: [`docs/troubleshooting.md`](docs/troubleshooting.md).

## Settings

Settings are kept in files on the server, not in the code:

| File | Contains | After editing |
|---|---|---|
| `/etc/devops-webapp/webapp.env` | App name, environment, gunicorn options | `sudo systemctl restart webapp` |
| `/etc/devops-webapp/healthcheck.env` | Address to check, log file, warning limits | Nothing; used on the next run |

The examples they are copied from are in `config/`.

## Health check

`healthcheck.sh` checks disk, memory, CPU and the app's `/health` page:

```
2026-12-17T20:01:40+00:00 OK    disk   22% used (limit 80%)
2026-12-17T20:01:40+00:00 OK    memory 35% used (limit 80%)
2026-12-17T20:01:41+00:00 OK    cpu    35% used (limit 90%)
2026-12-17T20:01:42+00:00 OK    app    https://127.0.0.1/health responded ok
```

Limits: disk 80%, memory 80%, CPU 90%. CPU is measured from two readings of
`/proc/stat` one second apart. It exits with `0` if all is well, `1` if there
is a warning, and `2` if a setting is wrong. To run it now:
`sudo systemctl start webapp-healthcheck`.

The timer uses `Persistent=true`, so a check missed while the server was off
runs as soon as it starts. Logs are rotated weekly and 8 weeks are kept.

## How the scripts handle errors

`setup.sh`:

- `set -Eeuo pipefail` stops at the first failed command, an unset variable,
  or a failure inside a pipe
- a `trap` on `ERR` prints the line and command that failed
- it checks before it acts: it needs root and Ubuntu, and it will not turn
  off SSH passwords unless the admin has a key
- new nginx and SSH configs are tested (`nginx -t`, `sshd -t`) before they
  are used; a bad SSH config is removed and SSH is left as it was
- it waits up to 5 minutes for the package lock, because a new server may
  still be updating itself
- it is safe to run again: it keeps an existing user, certificate and
  settings

`healthcheck.sh` does not use `set -e`, so one failed check does not stop the
others. It rejects limits that are not whole numbers from 0 to 100, and stops
if it cannot write its log.

Both scripts pass ShellCheck.

## Run the tests

```bash
# The app (any computer with Python 3.12)
python3 -m venv .venv && . .venv/bin/activate
pip install -r app/requirements-dev.txt
(cd app && python -m pytest)

# The health check (Linux only)
./tests/test_healthcheck.sh
```

Results on 23 December 2026: `5 passed` for the app, and 10 checks passed with
`0 test(s) failed` for the health check.

## Git workflow

Every change was made on its own branch and merged into `main` through a pull
request:

| PR | Branch | What it added |
|---|---|---|
| #1 | `feat/web-app` | The Flask app and its tests |
| #2 | `fix/escaping-test` | Fix for a test that failed in #1 |
| #3 | `feat/server-setup` | systemd service, nginx and `setup.sh` |
| #4 | `feat/security` | HTTPS, key-only SSH, firewall, troubleshooting write-up |
| #5 | `feat/monitoring` | Health check, timer and log rotation |
| #6 | `docs/readme` | This README |

- **Commits** follow the `type: summary` style (`feat:`, `fix:`, `test:`,
  `docs:`, `chore:`), with tests committed before the code they test.
- **Merge conflict:** `feat/security` and `feat/monitoring` both changed
  `setup.sh`. Both features were kept. Git missed a second problem: the health
  check still used `http://`, which now redirected, so it was changed to
  `https://`. See [`docs/merge-conflict.md`](docs/merge-conflict.md).
- **Tag:** `v1.0` marks the finished project, with a GitHub release.
- `.gitignore` keeps secrets (`.env`, keys), virtual environments, caches, logs
  and VM disk images out of Git.

PR #1 was merged while one of its tests failed, because a pipe hid the exit
code. PR #2 fixed it. Since then, test commands are run with `pipefail`.

## Project structure

```
app/       The Flask app and its tests
config/    Settings examples, plus nginx, SSH, systemd and logrotate files
scripts/   setup.sh and healthcheck.sh
tests/     Tests for the health check
docs/      Write-ups
```

## More documentation

- [Troubleshooting write-up](docs/troubleshooting.md): two deliberate faults, diagnosed and fixed
- [Merge conflict write-up](docs/merge-conflict.md): what clashed and how it was resolved

## Limits

- The server is a local virtual machine, so it is not reachable from the internet
- The certificate is self-signed, so browsers show a warning, and it is not renewed automatically
- The health check writes warnings to a log; it does not send alerts or fix problems
- Deployment is started by hand with `setup.sh`; there is no CI/CD pipeline
- The VM has 1 CPU, so the CPU check can warn for a few minutes after boot
  while Ubuntu installs updates
