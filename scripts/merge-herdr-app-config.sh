#!/usr/bin/env bash
# Keep Herdr's writable runtime files while applying the bindings we manage.
set -euo pipefail

target_dir=${1:?expected Herdr app config directory}
source_dir=${2:?expected migration data directory}
mkdir -p -- "$target_dir"
temp_dir=$(mktemp -d "$target_dir/.nixconf-migration.XXXXXXXX")
trap 'rm -rf -- "$temp_dir"' EXIT

# Stage and validate both files before making changes to either one.
for name in keys settings; do
  destination="$target_dir/$name.json"
  if [[ -L $destination || (-e $destination && ! -f $destination) ]]; then
    printf 'herdr-app: refusing to replace non-regular file: %s\n' "$destination" >&2
    exit 1
  fi
  if [[ -f $destination ]]; then
    cp -p -- "$destination" "$temp_dir/$name.before"
    touch "$temp_dir/$name.existed"
  else
    cp -- "$source_dir/$name.default.json" "$temp_dir/$name.before"
  fi
  jq -e -s '
    if length == 2 and (.[0] | type == "object") and (.[1] | type == "object")
    then .[0] * .[1]
    else error("expected two JSON objects") end
  ' "$temp_dir/$name.before" "$source_dir/$name.patch.json" >"$temp_dir/$name.after"
done

# Do not overwrite an app edit that happened while preparing the migration.
for name in keys settings; do
  destination="$target_dir/$name.json"
  if [[ -f $temp_dir/$name.existed ]]; then
    if [[ -L $destination || ! -f $destination ]] || ! cmp -s -- "$destination" "$temp_dir/$name.before"; then
      printf 'herdr-app: %s changed during migration; retry activation\n' "$destination" >&2
      exit 1
    fi
  elif [[ -e $destination || -L $destination ]]; then
    printf 'herdr-app: %s appeared during migration; retry activation\n' "$destination" >&2
    exit 1
  fi
done

for name in keys settings; do
  destination="$target_dir/$name.json"
  backup="$destination.nixconf-before-migration"
  if [[ -f $temp_dir/$name.existed ]] && cmp -s -- "$temp_dir/$name.before" "$temp_dir/$name.after"; then
    rm -- "$temp_dir/$name.after"
    continue
  fi
  if [[ -f $temp_dir/$name.existed ]]; then
    if [[ -L $backup || (-e $backup && ! -f $backup) ]]; then
      printf 'herdr-app: refusing unsafe backup path: %s\n' "$backup" >&2
      exit 1
    fi
    if [[ ! -e $backup ]]; then
      cp -p -- "$temp_dir/$name.before" "$backup"
    fi
    chmod --reference="$temp_dir/$name.before" "$temp_dir/$name.after"
  else
    chmod 600 "$temp_dir/$name.after"
  fi
done

for name in keys settings; do
  destination="$target_dir/$name.json"
  [[ -f $temp_dir/$name.after ]] || continue
  mv -f -- "$temp_dir/$name.after" "$destination"
  printf 'herdr-app: updated %s\n' "$destination"
done
