#!/bin/sh
set -eu

retention_minutes="${RETENTION_MINUTES:-10080}"
case "$retention_minutes" in
  ''|*[!0-9]*)
    echo "RETENTION_MINUTES must be a non-negative integer" >&2
    exit 2
    ;;
esac

newest_summary="$(find /data -maxdepth 1 -type f \
  -name 'dump-????-??-??T??:??:??-summary.dfs' -print \
  | sed 's|.*/||' | sort | tail -n 1)"

if [ -z "$newest_summary" ]; then
  echo 'No completed Dragonfly snapshot groups found; leaving files untouched.'
  exit 0
fi

for summary in /data/dump-????-??-??T??:??:??-summary.dfs; do
  [ -f "$summary" ] || continue
  summary_name="${summary##*/}"
  if [ "$summary_name" = "$newest_summary" ]; then
    continue
  fi

  if ! find "$summary" -maxdepth 0 -type f -mmin "+${retention_minutes}" -print -quit | grep -q .; then
    continue
  fi

  snapshot_prefix="${summary%-summary.dfs}"
  for snapshot_file in "${snapshot_prefix}"-*.dfs; do
    [ -f "$snapshot_file" ] || continue
    echo "Removing expired Dragonfly snapshot file: ${snapshot_file##*/}"
    rm -f -- "$snapshot_file"
  done
done
