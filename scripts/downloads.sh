#!/bin/bash
# Download counts per release, from GitHub's own counters. No telemetry: nothing
# reaches users. The updater fetches the .dmg and its .sig, so .sig downloads
# roughly equal installs that auto-updated; .dmg minus .sig = manual downloads.
# Usage: ./scripts/downloads.sh [number of releases, default 10]
set -euo pipefail

limit="${1:-10}"

gh api "repos/josbez/usage-meter/releases?per_page=100" --jq "
  .[:${limit}][] |
  ([.assets[] | select(.name | endswith(\".dmg\")) | .download_count] | add // 0) as \$dmg |
  ([.assets[] | select(.name | endswith(\".sig\")) | .download_count] | add // 0) as \$sig |
  [.tag_name, .published_at[:10], \$dmg, \$sig, (\$dmg - \$sig)] | @tsv
" | {
  printf "%-8s  %-10s  %5s  %13s  %6s\n" release date dmg "updates(.sig)" manual
  while IFS=$'\t' read -r tag date dmg sig manual; do
    printf "%-8s  %-10s  %5s  %13s  %6s\n" "$tag" "$date" "$dmg" "$sig" "$manual"
  done
}
