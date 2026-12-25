# Matcom Online Grader (MOG)

[![Discord](https://img.shields.io/badge/Discord-Join%20our%20community-7289DA?style=for-the-badge&logo=discord&logoColor=white)](https://discord.gg/ZVYCzPXMGa)

[![](mog/static/mog/images/logo.png)](mog/static/mog/images/logo.png)

## About

Matcom Online Grader (MOG) is a competitive programming platform designed for hosting programming contests and practice sessions. The platform is actively used for ICPC Caribbean Finals and other programming competitions.

🌐 **Live Platform**: [https://matcomgrader.com/](https://matcomgrader.com/)

## Features

- Contest management and hosting
- Real-time submission grading
- User rankings and statistics
- Problem management
- Team registration and management
- Multi-language support for competitive programming
- Caribbean ICPC staff management tools for official competition administration.

## Local Development Setup

### Using Docker (Recommended)

```bash
./updev.sh
```

This will set up the development environment using Docker containers.

#### Apple Silicon (arm64) Macs

The grader image is x86_64, like production, so it is built and run as
`linux/amd64` under emulation. This requires:

- **buildx** — `updev.sh` registers Homebrew's plugin automatically; install it
  with `brew install docker-buildx` if it's missing.
- **Rosetta emulation, not QEMU** — QEMU crashes the compiler. If you use
  [Colima](https://github.com/abiosoft/colima), start it with Rosetta:

  ```bash
  colima start --vz-rosetta --cpu 4 --memory 6
  ```

  Docker Desktop users should enable *Settings → General → Use Rosetta for
  x86/amd64 emulation*.

## Production

Production runs on one Linux server with Docker Compose, from
`docker/prod/docker-compose.yml`. Cloudflare sits in front of it: it serves the
site's DNS and HTTPS, and connects to the nginx container on the server.

### Deploying updates

On the server, from the repository checkout (`/root/judge`), run:

```bash
./scripts/deploy.sh
```

It pulls the latest `master`, builds the new images, applies the migrations,
collects the static files, and replaces the api, nginx and the two graders. The
top of the script describes each step. To try out a branch, check it out and
run `DEPLOY_BRANCH=my-branch ./scripts/deploy.sh`.

### Setting up a new server

`scripts/setup-server.sh` turns a fresh Ubuntu 24.04 server (x86_64) into the
running site: it installs Docker and the other packages it needs, turns on the
firewall, starts the database and deploys. It checks the server and the files
below before it changes anything, and it is safe to run again.

Before running it, as root on the server:

1. **Clone the repository.** Make an SSH key with `ssh-keygen -t ed25519`, add
   its public key to the GitHub repository as a read-only deploy key, and run
   `git clone git@github.com:MatcomOnlineGrader/judge.git /root/judge`.
2. **Copy the files that are not in git** from the old server, or create them
   again:

   | What | Where |
   | --- | --- |
   | App settings and secrets | `settings.ini` in the repository root (template: `settings.ini.template`) |
   | Cloudflare Origin CA certificate | `/etc/matcomgrader/ssl/origin.pem` and `origin.key` (or make a new one in Cloudflare under SSL/TLS → Origin Server) |
   | Backup secrets (`restic-password`, `rclone.conf`, `healthchecks.env`) | `~/.server/judge/backup`, see `backup/README.md` (for `--backups` and `--restore`) |
   | Grafana's admin login | `docker/prod/grafana.env` (only for `--monitoring`) |

Then run it from the checkout. It deploys the branch that is checked out:

```bash
cd /root/judge
./scripts/setup-server.sh
```

- `--restore FOLDER` replaces the database, media and problems with a backup
  that `backup/download.sh` downloaded into `FOLDER` (see `backup/README.md`).
  Nothing of the current data remains. It checks the backup first, and stops
  before deleting anything if the database dump is incomplete.
- `--backups` sets up the backups (`backup/setup.sh --cron`): every night at
  midnight US Eastern time a snapshot of the database, media and problems goes to an encrypted
  restic repository in Dropbox.
- `--monitoring` also starts Prometheus and Grafana (see "Monitoring" below).

The graders each have a core of their own, so their run times don't depend on
web traffic. `docker/prod/docker-compose.yml` pins them for a 6-core server. On
a server with fewer cores the script stops: change the `cpuset` values to fit,
and commit the change, because `deploy.sh` refuses to run with local changes.

When the script is done, finish by hand:

1. **Point the DNS at the server.** In Cloudflare, change the records that
   point to the old server's IP (the site and `www`) to the new IP, and keep
   them proxied. The SSL mode stays "Full (strict)". Don't change the email
   records: they must stay "DNS only".
2. **Check the site.** Open it over HTTPS, log in, and submit some solutions
   whose results you know. Compare their run times with the old server's,
   because the time limits depend on the CPU speed.

### Moving to a new server

Ahead of time, copy the backup secrets to the new server, run
`./scripts/setup-server.sh` once (it installs Docker), download a recent backup
with `backup/download.sh latest /root/restore`, and run
`./scripts/setup-server.sh --restore /root/restore`. Test it at
`http://<new server IP>/`. Don't use `--backups` yet: both servers would save
snapshots to the same repository under the same name, and the retention policy
could keep the new server's test snapshots instead of real ones. On the day of
the move:

1. On the old server, stop the site, so nothing changes after the last backup.
   Visitors see an error page until the move is done.

   ```bash
   docker compose -p prod -f docker/prod/docker-compose.yml stop api grader grader-2
   ```

2. On the old server, run `~/judge/backup/backup.sh`. Then remove the backup
   lines from the crontab, so the old server makes no more backups.
3. On the new server, download that last backup with
   `backup/download.sh latest /root/restore` (it only fetches what changed),
   and run `./scripts/setup-server.sh --restore /root/restore --backups`.
4. Switch the DNS, and check the site.

### Monitoring

Prometheus, Grafana and the exporters that feed them are in the `monitoring`
Compose profile, so they don't start unless you ask for them, with
`./scripts/setup-server.sh --monitoring`. They are at `/prometheus/` (behind
the login in `docker/prod/web-config.yml`) and `/grafana/`. gunicorn looks for
its metrics service only when it starts, so if monitoring starts after the
api, gunicorn's metrics begin at the next deploy. To turn monitoring off, run:

```bash
docker compose -p prod -f docker/prod/docker-compose.yml stop \
    prometheus grafana postgres_exporter node_exporter statsd_exporter
```

## Contributing

We welcome contributions! Join our Discord community to discuss features, report bugs, or get help with development.

[![Discord](https://img.shields.io/badge/Discord-Join%20our%20community-7289DA?style=for-the-badge&logo=discord&logoColor=white)](https://discord.gg/ZVYCzPXMGa)

## License

This project is licensed under the MIT License - see the [LICENSE](LICENSE) file for details.
