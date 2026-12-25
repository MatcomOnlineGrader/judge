# restic, rclone and resticprofile, copied from the official resticprofile image.
# backup/run.sh builds and runs this image, so the server and a development
# machine use the same versions.
FROM creativeprojects/resticprofile:0.35.0 AS tools

FROM alpine:3

# run.sh deletes the older copies of this image by this label.
LABEL judge-backup=true

RUN apk add --no-cache ca-certificates tzdata
COPY --from=tools /usr/bin/resticprofile /usr/bin/restic /usr/bin/rclone /usr/bin/

# The repository is the judge-backup folder of the "dropbox" rclone remote. The
# password and the rclone config come from the secrets folder that run.sh mounts.
# rclone writes refreshed Dropbox tokens back to rclone.conf, so that mount is
# writable.
ENV RESTIC_REPOSITORY=rclone:dropbox:judge-backup \
    RESTIC_PASSWORD_FILE=/secrets/restic-password \
    RCLONE_CONFIG=/secrets/rclone.conf \
    RESTIC_CACHE_DIR=/cache

WORKDIR /app
COPY profiles.yaml check-dump.sh /app/
RUN chmod +x /app/check-dump.sh

ENTRYPOINT []
