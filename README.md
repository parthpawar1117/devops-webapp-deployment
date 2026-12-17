# DevOps Web App Deployment

This project takes a small Python web app and puts it on an Ubuntu server the
way a real team would. One script, `setup.sh`, turns an empty server into a
working one that is:

- **Reliable:** the app starts at boot and restarts if it crashes
- **Secure:** SSH accepts keys only, a firewall allows three ports, and the site uses HTTPS
- **Monitored:** a health check runs every 5 minutes and logs warnings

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
| **gunicorn** | Runs the Flask app. Listens on `127.0.0.1`, so outsiders cannot reach it directly |
| **systemd** | Starts the app at boot, restarts it after a crash, and runs the health check |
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
certificate is self-signed. A public site would use a certificate from a
trusted provider such as Let's Encrypt, which needs a domain name.

## Check that it works

Run these on the server:

```bash
systemctl status webapp nginx             # are both running?
curl -k https://127.0.0.1/health          # {"status":"ok",...}
sudo ss -tlnp                             # which ports are open?
sudo ufw status                           # what does the firewall allow?
sudo tail /var/log/devops-webapp/health.log
```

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

It exits with `0` if all is well, `1` if there is a warning, and `2` if a
setting is wrong. To run it now: `sudo systemctl start webapp-healthcheck`.

## Run the tests

```bash
# The app (any computer with Python 3.12)
python3 -m venv .venv && . .venv/bin/activate
pip install -r app/requirements-dev.txt
(cd app && python -m pytest)

# The health check (Linux only)
./tests/test_healthcheck.sh
```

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
- The health check writes warnings to a log; it does not send alerts
