#!/usr/bin/env bash
# ==============================================================================
# Szkript neve : script_nev.sh
# Leírás       : Rövid, egyértelmű összefoglaló a szkript céljáról.
# Szerző       : Név <email@example.com>
# Verzió       : 1.0.0
# Létrehozva    : 2026-12-24
# Követelmények: bash 4+, curl, jq
# Használat    : ./script_nev.sh [-h|--help] [-v|--verbose] [argumentumok]
# ==============================================================================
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
