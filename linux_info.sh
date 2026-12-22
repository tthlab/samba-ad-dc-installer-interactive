#!/usr/bin/env bash
set -Eeuo pipefail

if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  linux_name="${PRETTY_NAME:-${NAME:-Linux}}"
else
  linux_name="$(uname -s)"
fi

running_user="$(id -un)"

printf 'Linux rendszer: %s\n' "$linux_name"
printf 'Futtató felhasználó: %s (UID: %s)\n' "$running_user" "$(id -u)"
