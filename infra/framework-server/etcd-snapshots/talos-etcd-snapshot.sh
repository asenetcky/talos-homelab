#!/bin/bash
set -uo pipefail

TALOSCONFIG="/home/admin/.talos/config"
SNAPSHOT_DIR="/mnt/unraid-backups/talos/etcd"
TIMESTAMP=$(date -u +%Y%m%dT%H%M%SZ)
SNAPSHOT_FILE="$SNAPSHOT_DIR/etcd-${TIMESTAMP}.snapshot"
PARTIAL_FILE="${SNAPSHOT_FILE}.partial"
LOG="$SNAPSHOT_DIR/last-run.log"
RETENTION=14

# Abort early if NFS mount is missing — prevents silently filling local disk.
mountpoint -q /mnt/unraid-backups || { echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) ERROR: /mnt/unraid-backups not mounted" >> "$LOG"; exit 2; }

talosctl --talosconfig "$TALOSCONFIG" etcd snapshot "$PARTIAL_FILE"
RC=$?

if [ $RC -eq 0 ]; then
  mv "$PARTIAL_FILE" "$SNAPSHOT_FILE"
else
  rm -f "$PARTIAL_FILE"
  echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) exit=$RC snapshot FAILED, partial removed" >> "$LOG"
  exit $RC
fi

echo "$(date -u +%Y-%m-%dT%H:%M:%SZ) exit=$RC file=$(basename "$SNAPSHOT_FILE")" >> "$LOG"

ls -t "$SNAPSHOT_DIR"/*.snapshot 2>/dev/null | tail -n +$((RETENTION + 1)) | xargs -r rm --
