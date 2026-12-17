#!/usr/bin/env bash
#
# Set up the web app on a fresh Ubuntu 24.04 server.
# Safe to run again: it repairs or updates an existing setup.
#
# Usage: sudo ./scripts/setup.sh

set -Eeuo pipefail

readonly SERVICE_USER=webapp
readonly INSTALL_DIR=/opt/devops-webapp
readonly CONFIG_DIR=/etc/devops-webapp
readonly TLS_CERT=/etc/ssl/certs/webapp.crt
readonly TLS_KEY=/etc/ssl/private/webapp.key
readonly LOG_DIR=/var/log/devops-webapp
REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
readonly REPO_DIR

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
die() { log "ERROR: $*" >&2; exit 1; }
trap 'log "ERROR: setup stopped at line $LINENO: $BASH_COMMAND" >&2' ERR

check_requirements() {
    [[ $EUID -eq 0 ]] || die "run this script with sudo"
    # shellcheck source=/dev/null
    . /etc/os-release
    [[ $ID == ubuntu ]] || die "this script supports Ubuntu only, found: $ID"
}

install_packages() {
    log "Installing packages"
    export DEBIAN_FRONTEND=noninteractive
    # A new server may still be updating itself, so wait for the package lock
    apt-get -o DPkg::Lock::Timeout=300 update -q
    apt-get -o DPkg::Lock::Timeout=300 install -yq \
        nginx python3-venv rsync curl dnsutils iputils-ping openssl ufw logrotate
}

create_service_user() {
    if id "$SERVICE_USER" &>/dev/null; then
        log "User $SERVICE_USER already exists"
    else
        log "Creating service user $SERVICE_USER (no login, no home folder)"
        useradd --system --user-group --no-create-home \
            --shell /usr/sbin/nologin "$SERVICE_USER"
    fi
}

create_directories() {
    log "Creating folders"
    # root owns everything; the app's group can read but not change it
    install -d -o root -g "$SERVICE_USER" -m 750 \
        "$INSTALL_DIR" "$INSTALL_DIR/app" "$CONFIG_DIR"
}

install_app() {
    log "Installing the app"
    rsync -a --delete --chown="root:$SERVICE_USER" --chmod=D750,F640 \
        --exclude=tests --exclude=__pycache__ --exclude=.pytest_cache \
        "$REPO_DIR/app/" "$INSTALL_DIR/app/"
    [[ -x $INSTALL_DIR/venv/bin/pip ]] || python3 -m venv "$INSTALL_DIR/venv"
    "$INSTALL_DIR/venv/bin/pip" install --quiet --disable-pip-version-check \
        -r "$INSTALL_DIR/app/requirements.txt"

    if [[ -f $CONFIG_DIR/webapp.env ]]; then
        log "Keeping existing settings in $CONFIG_DIR/webapp.env"
    else
        install -o root -g "$SERVICE_USER" -m 640 \
            "$REPO_DIR/config/webapp.env.example" "$CONFIG_DIR/webapp.env"
    fi
}

start_app() {
    log "Starting the app service"
    install -m 644 "$REPO_DIR/config/webapp.service" /etc/systemd/system/
    systemctl daemon-reload
    systemctl enable --quiet webapp
    systemctl restart webapp
}

create_certificate() {
    if [[ -f $TLS_CERT && -f $TLS_KEY ]]; then
        log "Keeping existing HTTPS certificate"
        return
    fi
    log "Creating a self-signed HTTPS certificate"
    local names="DNS:webapp.local,DNS:localhost,IP:127.0.0.1" ip
    for ip in $(hostname -I); do
        [[ $ip == *:* ]] || names+=",IP:$ip"
    done
    (
        umask 077 # the private key must never be readable by others
        openssl req -x509 -newkey rsa:2048 -nodes -days 365 \
            -subj "/CN=webapp.local" -addext "subjectAltName=$names" \
            -keyout "$TLS_KEY" -out "$TLS_CERT" 2>/dev/null
    )
    chmod 644 "$TLS_CERT"
}

configure_nginx() {
    log "Configuring nginx"
    install -m 644 "$REPO_DIR/config/nginx-webapp.conf" \
        /etc/nginx/sites-available/webapp
    ln -sfn /etc/nginx/sites-available/webapp /etc/nginx/sites-enabled/webapp
    rm -f /etc/nginx/sites-enabled/default
    nginx -t -q
    systemctl enable --quiet nginx
    systemctl reload-or-restart nginx
}

secure_ssh() {
    log "Allowing SSH login with keys only"
    local admin="${SUDO_USER:-root}" admin_home
    admin_home="$(getent passwd "$admin" | cut -d: -f6)"
    # Without a key, turning passwords off would lock the admin out
    [[ $admin != root ]] || die "run with sudo from a normal user: root SSH login will be disabled"
    [[ -s $admin_home/.ssh/authorized_keys ]] ||
        die "no SSH key found for $admin; add one before disabling passwords"

    local target=/etc/ssh/sshd_config.d/00-webapp-hardening.conf
    install -m 644 "$REPO_DIR/config/sshd-hardening.conf" "$target"
    if ! sshd -t; then
        rm -f "$target"
        die "SSH config is invalid; removed it and left SSH unchanged"
    fi
    systemctl reload-or-restart ssh
}

configure_firewall() {
    log "Allowing only SSH, HTTP and HTTPS through the firewall"
    ufw default deny incoming >/dev/null
    ufw default allow outgoing >/dev/null
    local port
    for port in 22 80 443; do
        ufw allow "$port/tcp" >/dev/null
    done
    ufw --force enable >/dev/null
}

install_monitoring() {
    log "Installing the health check (runs every 5 minutes)"
    install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 750 "$LOG_DIR"
    install -d -o root -g "$SERVICE_USER" -m 750 "$INSTALL_DIR/bin"
    install -o root -g "$SERVICE_USER" -m 750 \
        "$REPO_DIR/scripts/healthcheck.sh" "$INSTALL_DIR/bin/"
    if [[ ! -f $CONFIG_DIR/healthcheck.env ]]; then
        install -o root -g "$SERVICE_USER" -m 640 \
            "$REPO_DIR/config/healthcheck.env.example" "$CONFIG_DIR/healthcheck.env"
    fi
    install -m 644 "$REPO_DIR/config/logrotate-webapp" /etc/logrotate.d/devops-webapp
    install -m 644 "$REPO_DIR"/config/webapp-healthcheck.{service,timer} \
        /etc/systemd/system/
    systemctl daemon-reload
    systemctl enable --quiet --now webapp-healthcheck.timer
}

verify() {
    log "Checking that the app answers through nginx"
    curl --fail --silent --show-error --output /dev/null \
        --retry 10 --retry-delay 1 --retry-all-errors \
        --cacert "$TLS_CERT" https://127.0.0.1/health
    log "Setup finished successfully"
}

main() {
    check_requirements
    install_packages
    create_service_user
    create_directories
    install_app
    start_app
    create_certificate
    configure_nginx
    secure_ssh
    configure_firewall
    install_monitoring
    verify
}

main "$@"
