# Backups

Every night the server backs up the database, the media files and the problems'
tests to an encrypted [restic](https://restic.net) repository in Dropbox, in the
`judge-backup` folder of the project's Dropbox app.
[resticprofile](https://creativeprojects.github.io/resticprofile/) runs the
steps in `profiles.yaml`, and [rclone](https://rclone.org) talks to Dropbox.
Each run uploads only the files that changed. Without the repository password
nothing in Dropbox can be read.

## How it works

Cron runs `backup/backup.sh` every night at midnight US Eastern time.
`setup.sh` turns that into the server's own time when it adds the job. It dumps the database on the
host into a temporary folder (`pg_dump`, as the old `backup.sh` did), then runs
`backup/run.sh resticprofile backup`, and deletes the dump when that ends.
`run.sh` builds the image in `Dockerfile` and runs one short-lived container per
command, so the server and a development machine use the same tools. The
container sees only the secrets folder, the dump, the media folder of the
`prod_varwww` volume and the `prod_problems` volume (all three read-only), a
docker volume with restic's cache and, for a download, the folder it downloads
into. It isn't on the app's network and never gets the database credentials.

The profile first runs `check-dump.sh`, which fails the run when the dump is
missing or truncated, so a broken dump never becomes the latest backup. restic
then takes one snapshot of `/database`, `/media` and `/problems`, so all three
always come from the same night. It keeps 7 daily, 4 weekly and 6 monthly
snapshots. Each snapshot is complete on its own, and files that didn't change
are stored once for all of them. Deleting the data of forgotten snapshots
(prune) rewrites files in Dropbox, so it runs once a week. On Sundays, two
hours after the backup, `run.sh resticprofile check` reads a random tenth of the repository back and
verifies it. The logs are in `/var/log/judge-backup`.

[Healthchecks.io](https://healthchecks.io) watches both jobs, one check each.
Cron runs them through `backup/monitor.sh`, which pings `/start` when a job
starts, the check's URL when it succeeds and `/fail` when it fails. The pings are
sent from outside the job, so a failure at any step is reported, also one before
the backup container starts. When the server can't ping at all, the alert comes
because no ping arrives in time.

## Secrets

The server keeps them in `~/.server/judge/backup` (`chmod 700`, files
`chmod 600`). None of them is in git.

- `restic-password` opens the repository. Without it nothing in the backup can
  be read, so keep a copy in the password manager.
- `rclone.conf` is the Dropbox access: a remote named `dropbox` with the
  Dropbox app's key (`client_id`), secret (`client_secret`) and a token that
  holds a refresh token. To make a new one, run
  `rclone authorize dropbox APP_KEY APP_SECRET` on a machine with a browser
  (the app needs `http://localhost:53682/` among its redirect URIs) and put the
  token it prints in the file:

  ```ini
  [dropbox]
  type = dropbox
  client_id = APP_KEY
  client_secret = APP_SECRET
  token = {"access_token":"...","token_type":"bearer","refresh_token":"...","expiry":"..."}
  ```

- `healthchecks.env` holds the ping URLs of the two checks,
  `HEALTHCHECKS_BACKUP_URL=https://hc-ping.com/<uuid>` and
  `HEALTHCHECKS_CHECK_URL=...`, copied from Healthchecks.io. Without it the jobs
  run but ping nothing.

## Server

With `rclone.conf` (and `healthchecks.env`) in place, `backup/setup.sh` checks
the Dropbox access and that `restic-password` opens the repository. When there
is no repository yet, it creates one with a new password, which then goes in the
password manager. `backup/setup.sh --cron` also adds the nightly backup and the
weekly check to root's crontab; `scripts/setup-server.sh --backups` runs it.
Running it again skips what already exists.

## Download and restore

On a development machine, `backup/setup-local.sh root@SERVER` copies
`restic-password` and `rclone.conf` from the server, once. Then

```bash
backup/download.sh [SNAPSHOT] [FOLDER]
```

downloads a snapshot, the latest by default, decrypted into
`~/Downloads/judge-backup`: `database/judge.sql`, `media/` and `problems/`.
restic verifies every file and the script checks that the dump is complete. A
second download into the same folder only fetches what changed.

`scripts/restore.sh FOLDER` replaces the database, media and problems of the
local development containers with that download (for production, see the top of
the script), and `scripts/setup-server.sh --restore FOLDER` does the same on a
new server. The download holds the users' data, so delete it when done.

## Other commands

```bash
backup/run.sh restic snapshots                 # list the snapshots
backup/monitor.sh BACKUP backup/backup.sh      # run a backup now (server)
backup/run.sh resticprofile check              # verify the repository
backup/run.sh restic ls latest /database       # list files in a snapshot
```
