#!/bin/bash

# Server Setup Script
# Turns a fresh Ubuntu server into a running MOG: installs what production
# needs, starts the database and deploys. Run it as root, from the repository
# checkout. It is safe to run again: every step checks what is already done.
#
# Before running it (see "Setting up a new server" in README.md):
#   - clone the repository with a GitHub deploy key
#   - copy settings.ini and the Cloudflare Origin CA certificate into place
#   - for --backups, copy the backup secrets to ~/.server/judge/backup
#
# Usage: ./scripts/setup-server.sh [--restore FOLDER] [--backups] [--monitoring]
#
# Steps:
#   1. Check the server and the files that are not in git. Nothing changes on
#      the server until these checks pass.
#   2. Install the missing packages and Docker Engine (from Docker's apt
#      repository).
#   3. Turn on the firewall: only SSH, HTTP and HTTPS come in.
#   4. Build the images and start the database.
#   5. With --restore: replace the database, media and problems with a backup
#      downloaded with backup/download.sh.
#   6. With --monitoring: start Prometheus, Grafana and the exporters. Before
#      the deploy, because gunicorn looks for its metrics service only when it
#      starts.
#   7. Deploy the branch that is checked out (scripts/deploy.sh).
#   8. With --backups: set up the backups and run them every night
#      (backup/setup.sh --cron).

set -euo pipefail  # Exit on error, undefined variables, and pipe failures

# Configuration
COMPOSE_FILE="docker/prod/docker-compose.yml"
# The volume names (prod_varwww, prod_problems) that backup/run.sh reads come
# from this project name
COMPOSE_PROJECT="prod"
SSL_DIR="/etc/matcomgrader/ssl"
MONITORING_SERVICES=(prometheus grafana postgres_exporter node_exporter statsd_exporter)

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

log_info() {
    echo -e "${GREEN}[INFO]${NC} $1" >&2
}

log_warn() {
    echo -e "${YELLOW}[WARN]${NC} $1" >&2
}

log_error() {
    echo -e "${RED}[ERROR]${NC} $1" >&2
}

die() {
    log_error "$1"
    exit 1
}

compose() {
    docker compose -p "$COMPOSE_PROJECT" -f "$COMPOSE_FILE" "$@"
}

usage() {
    echo "Usage: $0 [--restore FOLDER] [--backups] [--monitoring]"
    echo ""
    echo "Set up this server to run MOG, and deploy the branch that is checked out."
    echo "Run it as root, inside the repository checkout. Safe to run again."
    echo ""
    echo "Options:"
    echo "  --restore FOLDER  Replace the database, media and problems with a backup"
    echo "                    downloaded into FOLDER with backup/download.sh (see"
    echo "                    scripts/restore.sh). This deletes the current database."
    echo "  --backups         Set up the backups and run them every night at midnight"
    echo "                    US Eastern time (backup/setup.sh --cron). Needs"
    echo "                    ~/.server/judge/backup."
    echo "  --monitoring      Also start Prometheus, Grafana and the exporters."
    echo "                    Needs docker/prod/grafana.env."
}

RESTORE_FOLDER=""
WITH_BACKUPS=false
WITH_MONITORING=false

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --restore)
                [[ $# -ge 2 ]] || die "--restore needs a folder."
                [[ -d "$2" ]] || die "Restore folder '$2' does not exist."
                # Resolved now: the script moves to the repository root later
                RESTORE_FOLDER=$(realpath "$2")
                shift 2
                ;;
            --backups)
                WITH_BACKUPS=true
                shift
                ;;
            --monitoring)
                WITH_MONITORING=true
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                usage >&2
                exit 1
                ;;
        esac
    done
}

# Reads a value from /etc/os-release without loading its variables here
os_release() {
    (. /etc/os-release && eval "echo \"\${$1:-}\"")
}

check_server() {
    [[ $EUID -eq 0 ]] || die "Run this script as root."
    [[ "$(uname -m)" == "x86_64" ]] || die "The server must be x86_64: the grader image is linux/amd64 only."
    [[ "$(os_release ID)" == "ubuntu" ]] || die "This script only supports Ubuntu."
    if [[ "$(os_release VERSION_ID)" != "24.04" ]]; then
        log_warn "This script was tested on Ubuntu 24.04; this server runs $(os_release PRETTY_NAME)."
    fi
    # isolate gives each run its own cgroup (docker/isolate/setup-cgroups.sh)
    [[ "$(stat -fc %T /sys/fs/cgroup)" == "cgroup2fs" ]] || die "isolate needs cgroup v2, which this server doesn't use."

    # A container pinned to a core the server lacks can't start
    local highest cores
    highest=$(grep -oE '(&other_cores|cpuset:)[[:space:]]*"[0-9,-]+"' "$COMPOSE_FILE" |
        grep -oE '"[0-9,-]+"' | grep -oE '[0-9]+' | sort -n | tail -1) ||
        die "Could not read the CPU pinning (cpuset) from $COMPOSE_FILE."
    cores=$(nproc)
    if (( highest >= cores )); then
        die "$COMPOSE_FILE pins containers to cores up to $highest, but this server has $cores (0-$((cores - 1))). Change its cpuset values to fit, and commit the change."
    fi
    if (( highest + 1 < cores )); then
        log_warn "This server has $cores cores, but $COMPOSE_FILE only uses cores 0-$highest."
    fi
}

check_files() {
    # Ready for the certificate to be copied in
    mkdir -p "$SSL_DIR"

    local missing=()
    [[ -f settings.ini ]] || missing+=("settings.ini: copy it from the old server, or fill in settings.ini.template")
    [[ -f "$SSL_DIR/origin.pem" ]] || missing+=("$SSL_DIR/origin.pem: the Cloudflare Origin CA certificate")
    [[ -f "$SSL_DIR/origin.key" ]] || missing+=("$SSL_DIR/origin.key: the certificate's private key")
    if $WITH_BACKUPS && [[ ! -f "$HOME/.server/judge/backup/rclone.conf" ]]; then
        missing+=("$HOME/.server/judge/backup/rclone.conf: the backup's Dropbox access, with restic-password and healthchecks.env (see backup/README.md)")
    fi
    if $WITH_MONITORING && [[ ! -f docker/prod/grafana.env ]]; then
        missing+=("docker/prod/grafana.env: Grafana's admin login (GF_SECURITY_ADMIN_USER, GF_SECURITY_ADMIN_PASSWORD)")
    fi
    if (( ${#missing[@]} > 0 )); then
        log_error "These files are missing:"
        printf '  - %s\n' "${missing[@]}" >&2
        exit 1
    fi

    # The api logs in with settings.ini's password, but the database is
    # created with the one in the compose file
    local settings_pass compose_pass
    settings_pass=$(sed -n 's/^DATABASE_PASS[[:space:]]*[:=][[:space:]]*//p' settings.ini | sed 's/[[:space:]]*$//' | head -1)
    compose_pass=$(sed -n 's/.*POSTGRES_PASSWORD=//p' "$COMPOSE_FILE" | head -1)
    if [[ "$settings_pass" != "$compose_pass" ]]; then
        die "DATABASE_PASS in settings.ini doesn't match POSTGRES_PASSWORD in $COMPOSE_FILE."
    fi
    if grep -qiE '^DEBUG[[:space:]]*[:=][[:space:]]*true' settings.ini; then
        log_warn "settings.ini has DEBUG set to true; production should use false."
    fi
}

install_packages() {
    local missing=() pkg
    for pkg in ca-certificates curl git ufw cron; do
        dpkg -s "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
    done
    if (( ${#missing[@]} > 0 )); then
        log_info "Installing ${missing[*]}..."
        apt-get update
        DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}"
    fi
}

# As in https://docs.docker.com/engine/install/ubuntu/
install_docker() {
    if command -v docker >/dev/null && docker compose version >/dev/null 2>&1 &&
        docker buildx version >/dev/null 2>&1; then
        log_info "Docker is installed: $(docker --version)"
    else
        log_info "Installing Docker Engine from Docker's apt repository..."
        install -m 0755 -d /etc/apt/keyrings
        curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
        chmod a+r /etc/apt/keyrings/docker.asc
        cat >/etc/apt/sources.list.d/docker.sources <<EOF
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(os_release UBUNTU_CODENAME)
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
EOF
        apt-get update
        DEBIAN_FRONTEND=noninteractive apt-get install -y \
            docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
    fi
    systemctl enable --now docker
}

# Docker's published ports bypass ufw, so only nginx publishes any (80, 443)
setup_firewall() {
    local ssh_port
    ssh_port=$(sshd -T 2>/dev/null | awk '$1 == "port" { print $2; exit }' || true)
    ssh_port="${ssh_port:-22}"
    log_info "Firewall: letting in SSH (port $ssh_port), HTTP and HTTPS..."
    ufw allow "$ssh_port/tcp" >/dev/null
    ufw allow 80/tcp >/dev/null
    ufw allow 443/tcp >/dev/null
    ufw --force enable >/dev/null
}

# Checks over TCP: on its first start, the postgres image runs a temporary
# server on the socket only, and it isn't ready until the real one listens
wait_for_database() {
    log_info "Waiting for the database..."
    for _ in $(seq 1 60); do
        if compose exec -T database pg_isready -h 127.0.0.1 -U judge >/dev/null 2>&1; then
            return 0
        fi
        sleep 2
    done
    die "The database did not start. Check its logs: docker compose -p $COMPOSE_PROJECT -f $COMPOSE_FILE logs database"
}

start_database() {
    log_info "Building the api and grader images (the first build takes a while)..."
    compose build api grader
    log_info "Starting the database..."
    compose up -d database
    wait_for_database
}

restore_backup() {
    log_info "Restoring the backup in $RESTORE_FOLDER..."
    # The graders must not grade while their database is replaced
    compose stop grader grader-2
    compose up -d api
    DB_CONTAINER_NAME="$COMPOSE_PROJECT-database" API_CONTAINER_NAME="$COMPOSE_PROJECT-api" \
        ./scripts/restore.sh "$RESTORE_FOLDER"
}

# deploy.sh applies the migrations, collects the static files, and starts the
# api, nginx and the graders
deploy() {
    local branch
    branch=$(git rev-parse --abbrev-ref HEAD)
    log_info "Deploying '$branch'..."
    DEPLOY_BRANCH="$branch" ./scripts/deploy.sh
}

# node_exporter runs on the host network, so Prometheus reaches it from the
# Docker network through the firewall
start_monitoring() {
    log_info "Starting the monitoring services..."
    compose --profile monitoring up -d "${MONITORING_SERVICES[@]}"
    local subnet
    subnet=$(docker network inspect "${COMPOSE_PROJECT}_default" --format '{{(index .IPAM.Config 0).Subnet}}')
    ufw allow from "$subnet" to any port 9100 proto tcp >/dev/null
}

schedule_backups() {
    log_info "Setting up the backups..."
    ./backup/setup.sh --cron
}

print_next_steps() {
    local ip
    ip=$(hostname -I | awk '{ print $1 }')
    log_info "Setup completed. Still to do by hand:"
    echo "  - Test the site at http://$ip/ (log in, submit solutions whose results you know)." >&2
    echo "  - In Cloudflare, point the site's DNS records at $ip (proxied)." >&2
    if ! $WITH_BACKUPS; then
        echo "  - Backups are not scheduled. Run this script again with --backups to schedule them." >&2
    fi
}

main() {
    parse_args "$@"

    # Work from the repository root, wherever the script is called from
    cd "$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"

    check_server
    check_files
    install_packages
    install_docker
    setup_firewall
    start_database
    if [[ -n "$RESTORE_FOLDER" ]]; then
        restore_backup
    fi
    if $WITH_MONITORING; then
        start_monitoring
    fi
    deploy
    if $WITH_BACKUPS; then
        schedule_backups
    fi
    print_next_steps
}

main "$@"
