#!/usr/bin/env bash
# ==============================================================================
# Kubuntu 26.04 (Btrfs, @ / @home): GRUB menü + Timeshift + grub-btrfs + APT hook
# Használat: sudo bash kubuntu-btrfs-timeshift-setup-v6.sh [--yes] [--from N] [--keep N] [--with-home]
# Naplók   : /var/log/kubuntu-btrfs-setup/  (futásonként külön fájl)
# ==============================================================================
set -Eeuo pipefail

LOG_DIR="/var/log/kubuntu-btrfs-setup"
GRUB_FILE="/etc/default/grub"
GRUB_DIR="/etc/default/grub.d"
TS_CONF="/etc/timeshift/timeshift.json"
SRC_DIR="/usr/local/src/grub-btrfs"
REPO="https://github.com/Antynea/grub-btrfs.git"
OVERRIDE="/etc/systemd/system/grub-btrfsd.service.d/override.conf"
GB_CONF="/etc/default/grub-btrfs/config"
MENU_NAME="Snapshots"
HELPER="/usr/local/sbin/timeshift-apt-pre-invoke.sh"
HOOK="/etc/apt/apt.conf.d/80-timeshift-btrfs"
TOTAL=5
TS_DEFAULT="/etc/timeshift/default.json"
WANT_HOME=false
APT_UPDATED=false

AUTO=false
FROM=1
KEEP=10

usage() {
  cat <<'EOF'
Kapcsolók:
  -y, --yes    Nem kérdez: a javasolt választ használja (a kész lépést kihagyja)
  --from N     Kezdés az N. szakasztól (1-5)
  --keep N     Ennyi APT pillanatkép marad meg (alap: 10, 0 = nincs törlés)
  --with-home  A /home is kerüljön a pillanatképekbe, kérdés nélkül
  -h, --help   Súgó
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -y|--yes) AUTO=true ;;
    --from) [[ "${2:-}" =~ ^[1-5]$ ]] || { echo "--from: 1-5" >&2; exit 2; }; FROM="$2"; shift ;;
    --keep) [[ "${2:-}" =~ ^[0-9]{1,3}$ ]] || { echo "--keep: 0-999" >&2; exit 2; }; KEEP=$((10#$2)); shift ;;
    --with-home) WANT_HOME=true ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Ismeretlen kapcsoló: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

[ "$(id -u)" -eq 0 ] || { echo "Futtasd sudo-val." >&2; exit 1; }

mkdir -p "$LOG_DIR"
LOG="${LOG_DIR}/$(date +%Y%m%d-%H%M%S).log"
: > "$LOG"
chmod 600 "$LOG"

# --- Naplózás: a képernyőn rövid és színes, a fájlban teljes és színkód nélkül
if [ -t 1 ]; then
  R=$'\033[0m' B=$'\033[1m' G=$'\033[32m' Y=$'\033[33m' E=$'\033[31m' C=$'\033[36m'
else
  R="" B="" G="" Y="" E="" C=""
fi

log()  { printf '%s %-5s %s\n' "$(date '+%F %T')" "$1" "$2" >> "$LOG"; }
say()  { printf '%s\n' "$*"; log INFO "$*"; }
ok()   { printf '  %s✔%s %s\n' "$G" "$R" "$*"; log OK "$*"; }
warn() { printf '  %s!%s %s\n' "$Y" "$R" "$*"; log WARN "$*"; }
die()  { printf '  %s✘ %s%s\n  Napló: %s\n' "$E" "$*" "$R" "$LOG"; log ERROR "$*"; exit 1; }

trap 'rc=$?; die "Váratlan hiba (kód: $rc, sor: $LINENO): $BASH_COMMAND"' ERR

# run "leírás" parancs...  -> a kimenet a naplóba megy, hiba esetén a vége látszik
run() {
  local desc="$1" start=$SECONDS rc=0
  shift
  log RUN "$desc :: $*"
  printf '  … %s\r' "$desc"
  "$@" >> "$LOG" 2>&1 </dev/null || rc=$?
  printf '\033[2K'
  if [ "$rc" -ne 0 ]; then
    printf '%s--- a parancs utolsó sorai ---%s\n' "$E" "$R"
    tail -n 15 "$LOG"
    die "$desc (kód: $rc)"
  fi
  ok "$desc ($((SECONDS - start)) mp)"
}

# Csomagtelepítés. A frissítési lista csak egyszer fut le.
apt_install() {
  if ! $APT_UPDATED; then
    run "Csomaglista frissítése" apt-get update
    APT_UPDATED=true
  fi
  run "Telepítés: $*" env DEBIAN_FRONTEND=noninteractive \
    apt-get install -y \
    -o Dpkg::Options::=--force-confdef \
    -o Dpkg::Options::=--force-confold "$@"
}

# A kimenetet előbb változóba tesszük: "parancs | grep -q" pipefail mellett
# hamis hibát adhat.
contains() {
  local needle="$1" out
  shift
  out="$("$@" 2>/dev/null)" || return 1
  grep -qF -- "$needle" <<< "$out"
}

# Előfeltétel: a Timeshift telepítve és Btrfs módban van (3. szakasz).
require_timeshift_btrfs() {
  command -v timeshift >/dev/null || die "A Timeshift nincs telepítve. Futtasd a 3. szakaszt (vagy a --from 3 kapcsolót)."
  grep -qsE '"btrfs_mode"[[:space:]]*:[[:space:]]*"true"' "$TS_CONF" \
    || die "A Timeshift nincs Btrfs módban ($TS_CONF). Futtasd a 3. szakaszt."
}

# --- Felhasználói clearmenu alias (idempotens, nem root-ra) ------------------
apply_clearmenu_alias() {
  local target_user="${SUDO_USER:-}"
  [ -n "$target_user" ] && [ "$target_user" != "root" ] || return 0
  local home_dir rc_file line
  home_dir=$(getent passwd "$target_user" | cut -d: -f6)
  [ -n "$home_dir" ] && [ -d "$home_dir" ] || return 0
  rc_file="$home_dir/.bashrc"
  line="alias clearmenu='kbuildsycoca6 --noincremental'"

  touch "$rc_file"
  grep -qxF "$line" "$rc_file" || printf '\n%s\n' "$line" >> "$rc_file"
  chown "$target_user":"$(id -gn "$target_user")" "$rc_file"
  ok "clearmenu alias beállítva: $rc_file"
}

# --- 1. Ellenőrzés (csak olvas) ----------------------------------------------
title_1="Rendszer ellenőrzése"
info_1="Btrfs gyökér, írhatóság, @ és @home alkötet, szabad hely. Semmit nem módosít."
done_1() { return 1; }
phase_1() {
  [ "$(findmnt -no FSTYPE /)" = "btrfs" ] || die "A / nem Btrfs, a script itt nem használható."
  ok "A / fájlrendszer Btrfs"

  local opts subs free
  opts="$(findmnt -no OPTIONS /)"
  [[ ",$opts," == *",rw,"* ]] || die "A / csak olvasható (pillanatképből indítottad?)."
  ok "A / írható"

  subs="$(btrfs subvolume list /)"
  printf '%s\n' "$subs" >> "$LOG"
  grep -qE 'path @$' <<< "$subs" || die "Nincs '@' alkötet."
  ok "Van '@' alkötet"
  if grep -qE 'path @home$' <<< "$subs"; then ok "Van '@home' alkötet"; else warn "Nincs '@home' alkötet"; fi

  free="$(df --output=avail -BG / | tail -n 1 | tr -dc '0-9')"
  if [ "$free" -lt 10 ]; then warn "Kevés a szabad hely: ${free} GB"; else ok "Szabad hely: ${free} GB"; fi
}

# --- Választható: /home a pillanatképekben ------------------------------------
home_in_snapshots() {
  grep -qsE '"include_btrfs_home(_for_backup)?"[[:space:]]*:[[:space:]]*"true"' "$TS_CONF"
}

ask_home() {
  local ans=""
  printf '\n%s[választható] /home a Timeshift pillanatképekben%s\n  A rendszer (@) mellett a saját fájljaidról (@home) is készül pillanatkép.\n' "$C" "$R"
  if home_in_snapshots; then
    ok "Ez már be van kapcsolva."
    WANT_HOME=true
    return 0
  fi
  if ! btrfs subvolume list / | grep -E 'path @home$' >/dev/null; then
    warn "Nincs '@home' alkötet, ez nem kapcsolható be."
    WANT_HOME=false
    return 0
  fi
  if ! $WANT_HOME && ! $AUTO; then
    printf '  %sBekapcsoljam? i = igen, Enter = nem:%s ' "$B" "$R" > /dev/tty
    IFS= read -r ans < /dev/tty || die "Nincs interaktív bemenet, használd: --yes"
    case "$ans" in i|I|igen|y|Y) WANT_HOME=true ;; esac
  fi
  log ASK "home a pillanatképekben: $WANT_HOME"
  if $WANT_HOME; then ok "Bekapcsolom"; else warn "A /home nem kerül a pillanatképekbe"; fi
}

# Beírja a kapcsolót a Timeshift konfigurációjába (ha kérted)
apply_home() {
  $WANT_HOME || return 0
  command -v timeshift >/dev/null || { warn "A Timeshift nincs telepítve, a /home beállítás elmarad."; return 0; }
  if home_in_snapshots; then return 0; fi
  if [ ! -f "$TS_CONF" ]; then
    mkdir -p "$(dirname "$TS_CONF")"
    if [ -f "$TS_DEFAULT" ]; then cp "$TS_DEFAULT" "$TS_CONF"; else echo '{}' > "$TS_CONF"; fi
  fi
  run "/home bekapcsolása a pillanatképekben" python3 -c '
import json, sys
path = sys.argv[1]
with open(path) as f:
    conf = json.load(f)
conf.pop("include_btrfs_home", None)
conf["btrfs_mode"] = "true"
conf["include_btrfs_home_for_backup"] = "true"
with open(path, "w") as f:
    json.dump(conf, f, indent=2)
' "$TS_CONF"
  home_in_snapshots || die "A beállítás nem került be: $TS_CONF"
}

# --- 2. GRUB -----------------------------------------------------------------
title_2="GRUB menü beállítása"
info_2="A menü minden indításkor 10 mp-ig látszik. Módosítja: /etc/default/grub (mentéssel)."
done_2() {
  grep -qx 'GRUB_TIMEOUT_STYLE=menu' "$GRUB_FILE" && grep -qx 'GRUB_TIMEOUT=10' "$GRUB_FILE"
}
set_grub_value() {
  if grep -qE "^[[:space:]]*#?[[:space:]]*$1=" "$GRUB_FILE"; then
    sed -i -E "s|^[[:space:]]*#?[[:space:]]*$1=.*|$1=$2|" "$GRUB_FILE"
  else
    printf '\n%s=%s\n' "$1" "$2" >> "$GRUB_FILE"
  fi
}
phase_2() {
  [ -w "$GRUB_FILE" ] || die "Nem írható: $GRUB_FILE"
  run "Biztonsági mentés" cp -p "$GRUB_FILE" "${GRUB_FILE}.bak.$(date +%Y%m%d-%H%M%S)"
  set_grub_value GRUB_TIMEOUT_STYLE menu
  set_grub_value GRUB_TIMEOUT 10
  done_2 || die "A GRUB értékek nem álltak be."
  ok "Értékek beállítva"
  if grep -qsE '^GRUB_TIMEOUT' "$GRUB_DIR"/*.cfg; then
    warn "A $GRUB_DIR mappa egyik fájlja felülírhatja az időzítést."
  fi
  run "update-grub" update-grub
}

# --- 3. Timeshift ------------------------------------------------------------
title_3="Timeshift telepítése és első pillanatkép"
info_3="Telepíti a Timeshiftet, Btrfs módban 'initial-setup' pillanatképet készít."
done_3() {
  if $WANT_HOME && ! home_in_snapshots; then return 1; fi
  command -v timeshift >/dev/null &&
    grep -qsE '"btrfs_mode"[[:space:]]*:[[:space:]]*"true"' "$TS_CONF" &&
    contains "initial-setup" timeshift --list
}
phase_3() {
  apt_install timeshift
  apply_home
  # Btrfs mód beírása, hogy a Timeshift ne rsync módban induljon
  if ! grep -qsE '"btrfs_mode"[[:space:]]*:[[:space:]]*"true"' "$TS_CONF"; then
    run "Btrfs mód beállítása" python3 -c '
import json, os, sys
path = sys.argv[1]
conf = {}
if os.path.exists(path):
    with open(path) as f:
        conf = json.load(f)
conf["btrfs_mode"] = "true"
with open(path, "w") as f:
    json.dump(conf, f, indent=2)
' "$TS_CONF"
  fi
  run "Első pillanatkép (initial-setup)" timeshift --create --btrfs --comments "initial-setup" --scripted --yes
  contains "initial-setup" timeshift --list || die "Az 'initial-setup' nincs a listában."
  ok "A pillanatkép szerepel a listában"
}

# --- 4. grub-btrfs -----------------------------------------------------------
title_4="grub-btrfs (pillanatképek a GRUB menüben)"
info_4="Letölti a GitHubról, telepíti, és Timeshift figyelésre állítja a szolgáltatást."
done_4() {
  [ -x /usr/bin/grub-btrfsd ] && grep -qs -- '--timeshift-auto' "$OVERRIDE" &&
    systemctl is-active --quiet grub-btrfsd &&
    grep -qsxF "GRUB_BTRFS_SUBMENUNAME=\"$MENU_NAME\"" "$GB_CONF"
}
phase_4() {
  require_timeshift_btrfs
  apt_install git make gawk inotify-tools
  if [ -d "$SRC_DIR/.git" ]; then
    run "Forrás frissítése" git -C "$SRC_DIR" pull --ff-only
  else
    [ ! -e "$SRC_DIR" ] || die "$SRC_DIR létezik, de nem git mappa. Nézd meg, és nevezd át."
    run "Forrás letöltése" git clone "$REPO" "$SRC_DIR"
  fi
  run "make install" make -C "$SRC_DIR" install

  # a menüpont neve (alapból az os-release NAME mezőjéből jön)
  [ -f "$GB_CONF" ] || die "Hiányzik: $GB_CONF"
  sed -i '/^#\{0,1\}GRUB_BTRFS_SUBMENUNAME=/d' "$GB_CONF"
  printf '\nGRUB_BTRFS_SUBMENUNAME="%s"\n' "$MENU_NAME" >> "$GB_CONF"
  ok "GRUB menüpont neve: $MENU_NAME"

  mkdir -p "$(dirname "$OVERRIDE")"
  printf '[Service]\nExecStart=\nExecStart=/usr/bin/grub-btrfsd --syslog --timeshift-auto\n' > "$OVERRIDE"
  ok "override.conf megírva"

  run "systemd újratöltése" systemctl daemon-reload
  run "Szolgáltatás engedélyezése" systemctl enable grub-btrfsd
  run "Szolgáltatás indítása" systemctl restart grub-btrfsd
  run "Szolgáltatás ellenőrzése" systemctl is-active grub-btrfsd
  run "update-grub" update-grub
}

# --- 5. APT hook + KDE értesítés ---------------------------------------------
title_5="Automatikus pillanatkép APT műveletek előtt"
info_5="Csomagművelet előtt pillanatképet készít (percenként legfeljebb egyet), KDE értesítést küld, rotálja a régi 'apt:' képeket."
done_5() {
  [ -x "$HELPER" ] && [ -f "$HOOK" ] && grep -qx "KEEP=$KEEP" "$HELPER"
}
phase_5() {
  require_timeshift_btrfs
  apt_install libnotify-bin

  cat > "$HELPER" <<'EOF'
#!/bin/sh
# APT Pre-Invoke: pillanatkép + KDE értesítés + régi "apt:" pillanatképek törlése
KEEP=@KEEP@
MIN_FREE_GB=5          # ennél kevesebb szabad helynél nem készít pillanatképet
MIN_INTERVAL=300       # másodperc: ennél rövidebb idő után nem készít újat
STAMP=/run/timeshift-apt.stamp
LOG=/var/log/timeshift-apt.log
[ -x /usr/bin/timeshift ] || exit 0

notify_kde() {
  urgency="$1"
  title="$2"
  body="$3"
  command -v runuser >/dev/null 2>&1 || return 0
  command -v notify-send >/dev/null 2>&1 || return 0

  for uid_dir in /run/user/*; do
    [ -d "$uid_dir" ] || continue
    uid="${uid_dir##*/}"
    [ "$uid" -ge 1000 ] 2>/dev/null || continue
    [ -S "$uid_dir/bus" ] || continue
    user_name=$(id -nu "$uid" 2>/dev/null) || continue

    runuser -u "$user_name" -- env \
      XDG_RUNTIME_DIR="$uid_dir" \
      DBUS_SESSION_BUS_ADDRESS="unix:path=$uid_dir/bus" \
      notify-send -a "Timeshift APT" -u "$urgency" "$title" "$body" >/dev/null 2>&1 || true
  done
}

# Egy APT-tranzakció több dpkg-hívást is indíthat: percenként csak egy pillanatkép
now=$(date +%s)
last=$(cat "$STAMP" 2>/dev/null || echo 0)
[ $((now - last)) -ge "$MIN_INTERVAL" ] || exit 0

# Szabad hely ellenőrzés a pillanatkép előtt
free_gb=$(df --output=avail -BG / | tail -n 1 | tr -dc '0-9')
if [ "${free_gb:-0}" -lt "$MIN_FREE_GB" ]; then
  echo "$(date '+%F %T') kihagyva: kevés a hely (${free_gb} GB)" >> "$LOG"
  notify_kde critical "Timeshift FIGYELMEZTETÉS" "Kevés a szabad hely (${free_gb} GB), nincs APT pillanatkép"
  exit 0
fi

# csak az aktuális (utolsó) APT bejegyzés parancsa
cmd=$(awk '/^Start-Date:/ {c=""} /^Commandline:/ {sub(/^Commandline: */, ""); c=$0} END {print c}' /var/log/apt/history.log 2>/dev/null)
cmd=$(printf '%s' "$cmd" | tr -d '"\n\r' | cut -c1-110)

echo "$(date '+%F %T') pillanatkép: ${cmd:-csomagművelet}" >> "$LOG"
if ! /usr/bin/timeshift --create --btrfs --comments "apt: ${cmd:-csomagművelet}" --scripted --yes >> "$LOG" 2>&1; then
  echo "FIGYELEM: a pillanatkép nem készült el, lásd: $LOG" >&2
  notify_kde critical "Timeshift HIBA" "A pillanatkép nem készült el (lásd: $LOG)"
  exit 0
fi
echo "$now" > "$STAMP"

notify_kde normal "Timeshift kész" "APT pillanatkép elkészült: ${cmd:-csomagművelet}"

[ "$KEEP" -gt 0 ] || exit 0
/usr/bin/timeshift --list 2>/dev/null |
  awk '/ apt: / && match($0, /[0-9]{4}-[0-9]{2}-[0-9]{2}_[0-9]{2}-[0-9]{2}-[0-9]{2}/) {print substr($0, RSTART, RLENGTH)}' |
  sort | head -n "-$KEEP" |
  while read -r snap; do
    echo "$(date '+%F %T') törlés: $snap" >> "$LOG"
    /usr/bin/timeshift --delete --snapshot "$snap" --scripted >> "$LOG" 2>&1 </dev/null || true
  done
exit 0
EOF
  sed -i "s/@KEEP@/$KEEP/" "$HELPER"
  chmod 755 "$HELPER"
  run "Segédscript szintaxisa" sh -n "$HELPER"

  printf 'DPkg::Pre-Invoke {\n  "%s";\n};\n' "$HELPER" > "$HOOK"
  chmod 644 "$HOOK"
  contains "$HELPER" apt-config dump || die "Az APT nem látja a hookot."
  ok "APT hook aktív"

  # próbafuttatás: a percenkénti korlát miatt a bélyegfájlt előbb töröljük
  rm -f /run/timeshift-apt.stamp
  run "Próbafuttatás" "$HELPER"
  contains "apt: " timeshift --list || die "Nem készült 'apt:' pillanatkép. Lásd: /var/log/timeshift-apt.log"
  ok "A próba pillanatkép elkészült"
}

# --- Kérdés ------------------------------------------------------------------
# Visszatérés: 0 = futtat, 1 = kihagy
ask() {
  local n="$1" def="f" ans info="info_$1"
  if "done_$n"; then
    def="k"
    ok "Úgy látom, ez már be van állítva."
  fi
  if $AUTO; then
    [ "$def" = "f" ]
    return
  fi
  local f="f = futtat" k="k = kihagy"
  if [ "$def" = "f" ]; then f="Enter = futtat"; else k="Enter = kihagy"; fi
  while true; do
    printf '  %s%s, %s, r = részletek, q = kilép:%s ' "$B" "$f" "$k" "$R" > /dev/tty
    IFS= read -r ans < /dev/tty || die "Nincs interaktív bemenet, használd: --yes"
    log ASK "$n. szakasz, válasz: '${ans:-$def}'"
    case "${ans:-$def}" in
      f|F|i|I) return 0 ;;
      k|K|s|S) return 1 ;;
      r|R) printf '  %s\n' "${!info}" > /dev/tty ;;
      q|Q) say "Kilépés."; summary; exit 0 ;;
      *) echo "  Nem értem: $ans" > /dev/tty ;;
    esac
  done
}

RESULTS=()
summary() {
  printf '\n%sÖsszegzés%s\n' "$B" "$R"
  local line
  for line in "${RESULTS[@]}"; do
    printf '  %s\n' "$line"
    log SUM "$line"
  done
  printf '  Teljes napló: %s\n' "$LOG"
}

main() {
  local n title info
  say "${B}Btrfs + Timeshift beállító${R}  (napló: $LOG)"
  for n in $(seq 1 "$TOTAL"); do
    title="title_$n" info="info_$n"
    # az 1. szakasz ellenőrzés, mindig lefut
    if [ "$n" -gt 1 ] && [ "$n" -lt "$FROM" ]; then
      RESULTS+=("– $n. ${!title}: átugorva (--from)")
      continue
    fi
    printf '\n%s[%d/%d] %s%s\n  %s\n' "$C" "$n" "$TOTAL" "${!title}" "$R" "${!info}"
    log STEP "[$n/$TOTAL] ${!title}"
    if [ "$n" -eq 1 ] || ask "$n"; then
      "phase_$n"
      RESULTS+=("✔ $n. ${!title}: lefutott")
    else
      warn "Kihagyva"
      RESULTS+=("– $n. ${!title}: kihagyva")
    fi
    if [ "$n" -eq 1 ]; then ask_home; fi
  done
  apply_home # akkor is, ha a 3. szakaszt kihagytad
  apply_clearmenu_alias
  if home_in_snapshots; then
    RESULTS+=("✔ /home: benne van a pillanatképekben")
  else
    RESULTS+=("– /home: nincs a pillanatképekben")
  fi
  summary
  say "Újraindítás után nézd meg a GRUB '$MENU_NAME' almenüjét (és új shellben elérhető a 'clearmenu' alias)."
}

main
