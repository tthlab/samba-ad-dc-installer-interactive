#!/usr/bin/env bash
# ==============================================================================
# Debian 13 Samba AD DC interaktív telepítő (Chrony + Reverse DNS + nftables)
# Script neve : samba_ad_dc_install_interactive.sh
# Verzió      : 1.2.0
#
# MIRE JÓ
#   Egy Debian 13 szerveren felépíti a Samba Active Directory tartományvezérlőt
#   (DC): hálózat és hosztnév, Samba AD provisioning, Chrony időszinkron,
#   fordított DNS zóna és PTR/SRV rekordok, nftables tűzfal, végső ellenőrzés.
#   Lépésenként kérdez rá, minden lépés idempotens (újrafuttatható).
#
# HASZNÁLAT
#   sudo bash samba_ad_dc_install_interactive.sh              # interaktív
#   sudo bash samba_ad_dc_install_interactive.sh --yes        # nem-interaktív
#   sudo bash samba_ad_dc_install_interactive.sh --from 4     # 4. fázistól
#   sudo bash samba_ad_dc_install_interactive.sh --help
#
#   Kapcsolók: -y/--yes, --from N (1-8), -h/--help
#   A 0. fázis (előfeltételek) mindig lefut.
#
# KONFIGURÁCIÓ
#   Alapértékek felülírhatók a /etc/samba-ad-setup.conf fájlban (vagy a
#   CONFIG_FILE környezeti változóval). A mentés beállításai (BACKUP_DIR,
#   BACKUP_KEEP_DAYS, BACKUP_TIMER) is felülírhatók ott. A fájl root tulajdonú, csak root írhatja
#   (600 vagy 644 jogosultság), mert a script shellként betölti.
#   AD_ADMIN_PASS helyett biztonságosabb az AD_ADMIN_PASS_FILE (600-as fájl)
#   vagy a /root/adpass fájl, ahonnan automatikusan olvassa a jelszót.
#
# NAPLÓK
#   /var/log/samba-ad-interactive/<időbélyeg>.log  (jogosultság: 600)
#   A jelszó nem kerül a naplóba.
#
# VERZIÓTÖRTÉNET
#   1.2.0  Új 8. fázis: rendszeres mentés (samba-tool domain backup online),
#          systemd timer, SHA-256 összeg, megőrzési idő alapú törlés.
#   1.1.0  A jelszó nem kerül naplóba, és a run() már csak a leírást logolja;
#          a provisioning jelszava környezeti változón adódik át (a samba-tool
#          --adminpass kapcsolója viszont marad, lásd a 4. fázist); pipefail az
#          alshellben is; kinit külön függvényben, a Kerberos-t használó fázisok
#          előtt (a --from miatti hiányzó jegy javítva); konfig-fájl
#          jogosultság-ellenőrzés; fájl átnevezve (dci -> dc).
#   1.0.0  Eredeti változat (gemini_samba_ad_dc_install_interactive.sh).
# ==============================================================================
set -Eeuo pipefail

SCRIPT_VERSION="1.2.0"
LOG_DIR="/var/log/samba-ad-interactive"
CONFIG_FILE="${CONFIG_FILE:-/etc/samba-ad-setup.conf}"
if [ -r "$CONFIG_FILE" ]; then
  # A konfig shellként fut root-ként: csak root tulajdonú, nem írható mások számára.
  if [ "$(stat -c '%u %A' "$CONFIG_FILE")" != "0 -rw-------" ] && \
     [ "$(stat -c '%u %A' "$CONFIG_FILE")" != "0 -rw-r--r--" ]; then
    echo "Nem biztonságos konfig jogosultság: $CONFIG_FILE (root:600 vagy 644 kell)" >&2
    exit 1
  fi
  # shellcheck disable=SC1090
  . "$CONFIG_FILE"
fi

: "${IFACE:=auto}"
: "${DC_SHORT:=dc}"
: "${DOMAIN_LOWER:=villszer.lan}"
: "${NETBIOS_UPPER:=VILLSZER}"
: "${DC_IP:=192.168.16.254}"
: "${DC_PREFIX:=24}"
: "${DC_GW:=192.168.16.1}"
: "${DNS_FORWARDER:=9.9.9.9}"
: "${SMB_MIN_PROTOCOL:=SMB3_11}"
: "${SMB_ENCRYPT:=desired}"
: "${ALLOW_OTHER_OS:=1}"
: "${ALLOW_NET_CHANGE:=0}"
: "${AD_ADMIN_PASS:=}"
: "${AD_ADMIN_PASS_FILE:=}"
: "${BACKUP_DIR:=/var/backups/samba-ad}"
: "${BACKUP_KEEP_DAYS:=14}"
: "${BACKUP_TIMER:=*-*-* 02:30:00}"

if ! declare -p NTP_POOLS >/dev/null 2>&1; then
  NTP_POOLS=("0.hu.pool.ntp.org" "1.hu.pool.ntp.org" "time.cloudflare.com")
fi

AUTO=false
FROM=1
TOTAL=8
CURRENT_STEP="INIT"
RESULTS=()

REALM_UPPER=""
DC_FQDN=""
DC_CIDR=""
LAN_SUBNET=""
REV_ZONE=""
REV_PTR_NAME=""

KRB5CCNAME="FILE:/run/samba-ad-interactive.ccache"
export KRB5CCNAME

usage() {
  cat <<'EOF'
Használat: sudo bash samba_ad_dc_install_interactive.sh [OPCIÓK]

Kapcsolók:
  -y, --yes    Nem-interaktív fázis-megerősítés (a paramétereket így is ellenőrzi)
  --from N     Kezdés az N. fázistól (1-8; a 0. előfeltétel mindig lefut)
  -h, --help   Súgó megjelenítése
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -y|--yes) AUTO=true ;;
    --from)
      [[ "${2:-}" =~ ^[1-8]$ ]] || { echo "--from: 1-8" >&2; exit 2; }
      FROM="$2"; shift
      ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Ismeretlen kapcsoló: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

[ "$(id -u)" -eq 0 ] || { echo "Futtasd sudo-val." >&2; exit 1; }

exec 9>/run/samba-ad-interactive.lock
flock -n 9 || { echo "Már fut egy másik példány." >&2; exit 1; }

mkdir -p "$LOG_DIR"
LOG="${LOG_DIR}/$(date +%Y%m%d-%H%M%S).log"
: > "$LOG"
chmod 600 "$LOG"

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

on_err() {
  local rc=$? line=$1 cmd="${2:-ismeretlen}"
  die "Hiba (kód: $rc, sor: $line, fázis: $CURRENT_STEP): $cmd"
}
cleanup() {
  kdestroy -c "${KRB5CCNAME#FILE:}" >/dev/null 2>&1 || true
  rm -f "${KRB5CCNAME#FILE:}" 2>/dev/null || true
  unset AD_ADMIN_PASS SAMBA_ADMIN_PASS 2>/dev/null || true
}
trap 'on_err "$LINENO" "$BASH_COMMAND"' ERR
trap cleanup EXIT

run() {
  local desc="$1" start=$SECONDS rc=0
  shift
  # Csak a leírás kerül a naplóba, az argumentumok (pl. jelszó) nem.
  log RUN "$desc"
  printf '  … %s\r' "$desc"
  "$@" >> "$LOG" 2>&1 </dev/null || rc=$?
  printf '\033[2K'
  if [ "$rc" -ne 0 ]; then
    printf '%s--- a napló utolsó sorai ---%s\n' "$E" "$R"
    tail -n 15 "$LOG"
    die "$desc (kód: $rc)"
  fi
  ok "$desc ($((SECONDS - start)) mp)"
}

assert() {
  local desc="$1"; shift
  if "$@" >/dev/null 2>&1; then
    ok "$desc"
  else
    die "$desc"
  fi
}

retry() {
  local n=$1 d=$2 i
  shift 2
  for ((i = 1; i <= n; i++)); do
    if "$@" >/dev/null 2>&1; then return 0; fi
    sleep "$d"
  done
  return 1
}

contains_str() { [[ "$1" == *"$2"* ]]; }

backup_once() {
  local t="$1" b="$1.bak.orig"
  if [ -e "$t" ] && [ ! -e "$b" ]; then
    cp -a "$t" "$b"
    log INFO "Eredeti mentve: $b"
  fi
}

# --- IPv4 segédek és interfész-felismerés -----------------------------------
valid_ipv4() {
  local ip=$1 o
  [[ $ip =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  IFS=. read -r -a o <<<"$ip"
  for x in "${o[@]}"; do (( x <= 255 )) || return 1; done
}
ip2int() { local a b c d; IFS=. read -r a b c d <<<"$1"; echo $(( (a<<24)|(b<<16)|(c<<8)|d )); }
int2ip() { local n=$1; echo "$(( (n>>24)&255 )).$(( (n>>16)&255 )).$(( (n>>8)&255 )).$(( n&255 ))"; }
net_addr() {
  local mask=$(( $2 == 0 ? 0 : (0xFFFFFFFF << (32 - $2)) & 0xFFFFFFFF ))
  int2ip $(( $(ip2int "$1") & mask ))
}

detect_iface() {
  local dev p n c
  local -a all=() up=()

  dev=$(ip -4 -o route show default 2>/dev/null \
        | awk '{for(i=1;i<=NF;i++) if($i=="dev"){print $(i+1); exit}}') || true
  if [ -n "${dev:-}" ]; then echo "$dev"; return 0; fi

  for p in /sys/class/net/*; do
    n=${p##*/}
    [ "$n" = lo ] && continue
    [ -e "$p/device" ] || continue
    [ -d "$p/wireless" ] && continue
    all+=("$n")
    c=$(cat "$p/carrier" 2>/dev/null || echo 0)
    [ "$c" = 1 ] && up+=("$n")
  done

  if   [ "${#all[@]}" -eq 1 ]; then echo "${all[0]}"
  elif [ "${#up[@]}"  -eq 1 ]; then echo "${up[0]}"
  else
    return 1
  fi
}

iface_has_ip() {
  local s
  s=$(ip -4 -o addr show dev "$IFACE" | awk '{print $4}')
  [[ " ${s//$'\n'/ } " == *" ${DC_CIDR} "* ]]
}

has_default_gw() {
  local r
  r=$(ip -4 route show default)
  [[ "$r" == *"via ${DC_GW}"* ]]
}

has_pkg() {
  local p=$1 st
  st=$(dpkg-query -W -f='${db:Status-Status}' "$p" 2>/dev/null || true)
  [ "$st" = "installed" ]
}

set_resolv() {
  if [ -e /etc/resolv.conf ] || [ -L /etc/resolv.conf ]; then
    backup_once /etc/resolv.conf
    rm -f /etc/resolv.conf
  fi
  printf 'search %s\nnameserver %s\n' "$DOMAIN_LOWER" "$1" > /etc/resolv.conf
  chmod 644 /etc/resolv.conf
}

recompute_derived() {
  DOMAIN_LOWER="${DOMAIN_LOWER,,}"
  NETBIOS_UPPER="${NETBIOS_UPPER^^}"
  DC_SHORT="${DC_SHORT,,}"
  REALM_UPPER="${DOMAIN_LOWER^^}"
  DC_FQDN="${DC_SHORT}.${DOMAIN_LOWER}"
  DC_CIDR="${DC_IP}/${DC_PREFIX}"
  LAN_SUBNET="$(net_addr "$DC_IP" "$DC_PREFIX")/${DC_PREFIX}"

  IFS=. read -r O1 O2 O3 O4 <<<"$DC_IP"
  if   (( DC_PREFIX >= 24 )); then REV_ZONE="${O3}.${O2}.${O1}.in-addr.arpa"; REV_PTR_NAME="${O4}"
  elif (( DC_PREFIX >= 16 )); then REV_ZONE="${O2}.${O1}.in-addr.arpa";       REV_PTR_NAME="${O4}.${O3}"
  else                             REV_ZONE="${O1}.in-addr.arpa";             REV_PTR_NAME="${O4}.${O3}.${O2}"
  fi
}

validate_all_inputs() {
  valid_ipv4 "$DC_IP" || die "Érvénytelen DC_IP: $DC_IP"
  valid_ipv4 "$DC_GW" || die "Érvénytelen DC_GW: $DC_GW"
  [[ $DC_PREFIX =~ ^[0-9]+$ ]] && (( DC_PREFIX >= 8 && DC_PREFIX <= 30 )) || die "Érvénytelen DC_PREFIX: $DC_PREFIX (8-30)"
  valid_ipv4 "$DNS_FORWARDER" || die "Érvénytelen DNS_FORWARDER: $DNS_FORWARDER"
  [[ $DC_SHORT =~ ^[a-z0-9]([a-z0-9-]{0,13}[a-z0-9])?$ ]] || die "Érvénytelen DC_SHORT: $DC_SHORT"
  [[ $NETBIOS_UPPER =~ ^[A-Z0-9-]{1,15}$ ]] || die "Érvénytelen NETBIOS_UPPER: $NETBIOS_UPPER"
  [ "${DC_SHORT^^}" != "$NETBIOS_UPPER" ] || die "A NetBIOS név nem egyezhet a hosztnévvel."
  [[ $DOMAIN_LOWER =~ ^[a-z0-9-]+(\.[a-z0-9-]+)+$ ]] || die "Érvénytelen DOMAIN_LOWER: $DOMAIN_LOWER"

  recompute_derived
  [ "$(net_addr "$DC_GW" "$DC_PREFIX")" = "$(net_addr "$DC_IP" "$DC_PREFIX")" ] \
    || die "A gateway ($DC_GW) nincs a $LAN_SUBNET alhálózatban."
  [ -d "/sys/class/net/${IFACE}" ] || die "Nincs ilyen hálózati interfész: $IFACE"

  if [ -z "$AD_ADMIN_PASS" ]; then
    local pfile=""
    if [ -n "$AD_ADMIN_PASS_FILE" ]; then pfile="$AD_ADMIN_PASS_FILE"
    elif [ -r /root/adpass ]; then pfile="/root/adpass"
    fi
    if [ -n "$pfile" ]; then
      AD_ADMIN_PASS=$(head -n1 "$pfile" | tr -d '\r')
    fi
  fi

  if [ -z "$AD_ADMIN_PASS" ]; then
    [ -r /dev/tty ] || die "Nincs jelszó és nincs interaktív /dev/tty."
    local pw1 pw2
    while true; do
      printf '  %sAD Administrator jelszó (min. 8 kar, 3 karaktertípus):%s ' "$B" "$R" > /dev/tty
      IFS= read -rs pw1 < /dev/tty; printf '\n' > /dev/tty
      printf '  %sAD Administrator jelszó újra:%s ' "$B" "$R" > /dev/tty
      IFS= read -rs pw2 < /dev/tty; printf '\n' > /dev/tty
      if [ "$pw1" != "$pw2" ]; then
        warn "A két jelszó nem egyezik, próbáld újra."
        continue
      fi
      local classes=0
      [[ $pw1 =~ [a-z]        ]] && classes=$((classes + 1))
      [[ $pw1 =~ [A-Z]        ]] && classes=$((classes + 1))
      [[ $pw1 =~ [0-9]        ]] && classes=$((classes + 1))
      [[ $pw1 =~ [^a-zA-Z0-9] ]] && classes=$((classes + 1))
      if [ "${#pw1}" -lt 8 ] || [ "$classes" -lt 3 ]; then
        warn "A jelszó nem felel meg a komplexitási követelménynek (min. 8 kar, 3 típus)."
        continue
      fi
      AD_ADMIN_PASS="$pw1"
      unset pw1 pw2
      break
    done
  fi
}

# --- Interaktív bekérés és áttekintés ---------------------------------------
ask_value() {
  local prompt="$1" current="$2" ans
  [ -r /dev/tty ] || { printf '%s' "$current"; return 0; }
  printf '  %s%s [%s]:%s ' "$B" "$prompt" "$current" "$R" > /dev/tty
  IFS= read -r ans < /dev/tty || ans=""
  if [ -z "$ans" ]; then
    printf '%s' "$current"
  else
    printf '%s' "$ans"
  fi
}

interactive_setup() {
  CURRENT_STEP="INTERAKTÍV BEÁLLÍTÁS"
  say "${B}Interaktív adatbekérés — Debian 13 Samba AD DC${R}  (napló: $LOG)"

  if [ ! -r /dev/tty ]; then
    warn "Nincs /dev/tty — alapértelmezett / környezeti értékek használata."
    recompute_derived
    return 0
  fi

  local detected_if="" default_if="$IFACE"
  if [ "$IFACE" = "auto" ]; then
    detected_if=$(detect_iface 2>/dev/null || true)
    [ -n "$detected_if" ] && default_if="$detected_if"
  fi

  printf '\n%s--- Tartomány és DC adatok ---%s\n' "$C" "$R" > /dev/tty
  DOMAIN_LOWER=$(ask_value "AD tartomány (FQDN)" "$DOMAIN_LOWER")
  local suggested_nb
  suggested_nb=$(printf '%s' "${DOMAIN_LOWER%%.*}" | tr '[:lower:]' '[:upper:]' | cut -c1-15)
  [ -n "$suggested_nb" ] || suggested_nb="$NETBIOS_UPPER"
  NETBIOS_UPPER=$(ask_value "NetBIOS tartománynév (max 15 nagybetű)" "${NETBIOS_UPPER:-$suggested_nb}")
  DC_SHORT=$(ask_value "DC rövid hosztnév" "$DC_SHORT")

  printf '\n%s--- Hálózati és DNS adatok ---%s\n' "$C" "$R" > /dev/tty
  IFACE=$(ask_value "Hálózati interfész" "$default_if")
  DC_IP=$(ask_value "DC statikus IPv4 címe" "$DC_IP")
  DC_PREFIX=$(ask_value "Alhálózati maszk prefix (8-30)" "$DC_PREFIX")
  DC_GW=$(ask_value "Alapértelmezett átjáró (Gateway)" "$DC_GW")
  DNS_FORWARDER=$(ask_value "Külső DNS forwarder" "$DNS_FORWARDER")

  recompute_derived

  printf '\n%s==============================================================================%s\n' "$B" "$R" > /dev/tty
  printf '%sBEÁLLÍTÁSOK ÁTTEKINTÉSE ÉS ELLENŐRZÉSE%s\n' "$B" "$R" > /dev/tty
  printf '%s==============================================================================%s\n' "$B" "$R" > /dev/tty
  printf '  Tartomány (Realm) : %s (%s)\n' "$DOMAIN_LOWER" "$REALM_UPPER" > /dev/tty
  printf '  NetBIOS név       : %s\n' "$NETBIOS_UPPER" > /dev/tty
  printf '  DC hosztnév / FQDN: %s / %s\n' "$DC_SHORT" "$DC_FQDN" > /dev/tty
  printf '  Interfész         : %s\n' "$IFACE" > /dev/tty
  printf '  DC IP / Prefix    : %s / LAN: %s\n' "$DC_CIDR" "$LAN_SUBNET" > /dev/tty
  printf '  Átjáró (Gateway)  : %s\n' "$DC_GW" > /dev/tty
  printf '  Reverse DNS zóna  : %s (PTR: %s)\n' "$REV_ZONE" "$REV_PTR_NAME" > /dev/tty
  printf '  DNS forwarder     : %s\n' "$DNS_FORWARDER" > /dev/tty
  printf '  SMB / Titkosítás  : min=%s, encrypt=%s\n' "$SMB_MIN_PROTOCOL" "$SMB_ENCRYPT" > /dev/tty
  printf '  Naplófájl         : %s\n' "$LOG" > /dev/tty
  printf '%s==============================================================================%s\n' "$B" "$R" > /dev/tty

  log INFO "Megadott paraméterek: FQDN=$DC_FQDN REALM=$REALM_UPPER NB=$NETBIOS_UPPER IFACE=$IFACE IP=$DC_CIDR GW=$DC_GW FWD=$DNS_FORWARDER REV=$REV_ZONE"

  while true; do
    printf '  %sIndulhat a telepítés? [Enter/i = igen, u = adatok módosítása, q = kilép]:%s ' "$B" "$R" > /dev/tty
    local confirm=""
    IFS= read -r confirm < /dev/tty || die "Nincs interaktív bemenet."
    case "${confirm,,}" in
      ""|"i"|"igen"|"y"|"yes")
        validate_all_inputs
        log OK "Paraméterek ellenőrizve és jóváhagyva."
        return 0
        ;;
      "u"|"újra"|"ujra"|"modosit"|"módosít")
        interactive_setup
        return 0
        ;;
      "q"|"quit"|"kilép"|"kilep")
        say "Telepítés megszakítva a felhasználó kérésére."
        exit 0
        ;;
      *)
        warn "Érvénytelen válasz: '$confirm'"
        ;;
    esac
  done
}

apply_nftables_config() {
  if ! command -v nft >/dev/null 2>&1; then
    run "nftables csomag telepítése" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends nftables
  fi

  backup_once /etc/nftables.conf
  local nft_tmp rules_loaded
  nft_tmp=$(mktemp /tmp/nftables.XXXXXX)
  cat > "$nft_tmp" <<EOF
#!/usr/sbin/nft -f
# Generálta: samba_ad_dc_install_interactive.sh
flush ruleset

table inet filter {
    chain input {
        type filter hook input priority 0; policy drop;

        ct state invalid drop
        ct state established,related accept
        iifname "lo" accept

        ip protocol icmp accept
        ip6 nexthdr icmpv6 accept

        # AD / Samba (csak a LAN-ról)
        ip saddr ${LAN_SUBNET} udp dport { 53, 88, 123, 389, 464 } accept
        ip saddr ${LAN_SUBNET} tcp dport { 22, 53, 88, 135, 389, 445, 464, 636, 3268, 3269 } accept
        ip saddr ${LAN_SUBNET} tcp dport 49152-65535 accept
    }

    chain forward {
        type filter hook forward priority 0; policy drop;
    }

    chain output {
        type filter hook output priority 0; policy accept;
    }
}
EOF
  run "nftables szintaxis ellenőrzése" nft -c -f "$nft_tmp"
  install -m 0755 "$nft_tmp" /etc/nftables.conf
  rm -f "$nft_tmp"

  systemctl unmask nftables.service 2>/dev/null || true
  run "systemd újratöltése" systemctl daemon-reload
  run "nftables engedélyezése" systemctl enable nftables.service
  run "nftables szabályok betöltése" nft -f /etc/nftables.conf
  if systemctl is-active --quiet nftables.service; then
    run "nftables újraindítása" systemctl restart nftables.service
  else
    run "nftables indítása" systemctl start nftables.service
  fi

  rules_loaded=$(nft list ruleset 2>/dev/null || true)
  contains_str "$rules_loaded" "49152-65535" || die "nftables szabálykészlet betöltése sikertelen."
  assert "nftables.service aktív" systemctl is-active --quiet nftables.service
  assert "nftables.service engedélyezett" systemctl is-enabled --quiet nftables.service
}

# --- 0. Előfeltételek --------------------------------------------------------
title_0="Előfeltételek és környezet ellenőrzése"
info_0="Ellenőrzi a szükséges parancsokat, az OS verziót és a hálózati feltételeket."
done_0() { return 1; }
phase_0() {
  CURRENT_STEP="0. Előfeltételek"
  local bin
  for bin in ip awk systemctl flock hostnamectl apt-get; do
    command -v "$bin" >/dev/null || die "Hiányzó parancs: $bin"
  done

  # shellcheck disable=SC1091
  . /etc/os-release
  if [ "${ID:-}" != "debian" ] || [ "${VERSION_ID%%.*}" != "13" ]; then
    if [ "$ALLOW_OTHER_OS" = 1 ]; then
      warn "Nem Debian 13 (${PRETTY_NAME:-?}) — folytatás ALLOW_OTHER_OS=1 mellett."
    else
      die "Csak Debian 13-ra van tesztelve (ALLOW_OTHER_OS=1-gyel felülírható)."
    fi
  else
    ok "Operációs rendszer: ${PRETTY_NAME:-Debian 13}"
  fi

  validate_all_inputs
  ok "Paraméterek, hálózat és interfész ($IFACE) ellenőrizve"
}

# --- 1. Hálózat, hostname, /etc/hosts, resolv.conf -------------------------
title_1="Hálózat, hostname, /etc/hosts és bootstrap DNS"
info_1="Beállítja a statikus IP-t ($DC_CIDR), átjárót ($DC_GW), hosztnevet ($DC_FQDN) és az /etc/hosts fájlt."
done_1() {
  [ "$(hostnamectl --static)" = "$DC_SHORT" ] &&
    [ "$(hostname -f 2>/dev/null || true)" = "$DC_FQDN" ] &&
    iface_has_ip && has_default_gw &&
    systemctl is-active --quiet systemd-networkd
}
phase_1() {
  CURRENT_STEP="1. Hálózat"
  if [ -n "${SSH_CONNECTION:-}" ] && ! iface_has_ip && [ "$ALLOW_NET_CHANGE" != 1 ]; then
    die "SSH kapcsolat aktív, és $IFACE címe még nem $DC_CIDR. Konzolról futtasd, vagy ALLOW_NET_CHANGE=1."
  fi

  run "Hosztnév beállítása ($DC_SHORT)" hostnamectl set-hostname "$DC_SHORT"

  local svc f
  for svc in NetworkManager networking; do
    if systemctl cat "${svc}.service" >/dev/null 2>&1 && \
       { systemctl is-enabled --quiet "${svc}.service" 2>/dev/null || systemctl is-active --quiet "${svc}.service"; }; then
      if [ "$svc" = networking ]; then
        backup_once /etc/network/interfaces
        printf 'auto lo\niface lo inet loopback\n' > /etc/network/interfaces
      fi
      run "${svc} letiltása" systemctl disable --now "${svc}.service"
    fi
  done

  if ! systemctl cat systemd-networkd.service >/dev/null 2>&1; then
    run "systemd-networkd telepítése" env DEBIAN_FRONTEND=noninteractive apt-get install -y systemd-networkd
  fi

  mkdir -p /etc/systemd/network
  backup_once "/etc/systemd/network/10-${IFACE}.network"
  cat > "/etc/systemd/network/10-${IFACE}.network" <<EOF
# Generálta: samba_ad_dc_install_interactive.sh
[Match]
Name=${IFACE}

[Network]
DHCP=no
Address=${DC_CIDR}
IPv6AcceptRA=no
LinkLocalAddressing=ipv6

[Route]
Gateway=${DC_GW}
EOF
  for f in /etc/systemd/network/*.network; do
    [ "$f" = "/etc/systemd/network/10-${IFACE}.network" ] && continue
    warn "Másik .network fájl ütközhet: $f"
  done

  systemctl disable --now systemd-resolved 2>/dev/null || true
  if dpkg -s resolvconf >/dev/null 2>&1; then
    run "resolvconf eltávolítása" env DEBIAN_FRONTEND=noninteractive apt-get purge -y resolvconf
  fi
  run "systemd-networkd engedélyezése" systemctl enable systemd-networkd
  run "systemd-networkd újraindítása" systemctl restart systemd-networkd
  networkctl reload 2>/dev/null || true
  networkctl reconfigure "$IFACE" 2>/dev/null || true

  retry 30 1 iface_has_ip   || die "A(z) $IFACE nem kapta meg a $DC_CIDR címet."
  retry 30 1 has_default_gw || die "Hiányzik az alapértelmezett route ($DC_GW)."
  ok "Hálózati cím és átjáró aktív ($DC_CIDR gw $DC_GW)"

  backup_once /etc/hosts
  cat > /etc/hosts <<EOF
127.0.0.1   localhost
${DC_IP}    ${DC_FQDN} ${DC_SHORT}

::1         localhost ip6-localhost ip6-loopback
ff02::1     ip6-allnodes
ff02::2     ip6-allrouters
EOF
  set_resolv "$DNS_FORWARDER"
  ok "Bootstrap resolver -> $DNS_FORWARDER"

  assert "FQDN (hostname -f) = $DC_FQDN" test "$(hostname -f)" = "$DC_FQDN"
  assert "getent hosts $DC_FQDN -> $DC_IP" env DC_FQDN="$DC_FQDN" DC_IP="$DC_IP" bash -c 'getent hosts "$DC_FQDN" | grep -qw "$DC_IP"'
  assert "Külső névfeloldás működik" getent hosts deb.debian.org
}

# --- 2. Csomagok -------------------------------------------------------------
title_2="Samba, Chrony, Kerberos és segédeszköz csomagok"
info_2="Telepíti a Samba AD DC, Chrony, Kerberos, DNS és diagnosztikai csomagokat."
done_2() {
  has_pkg samba && has_pkg chrony && has_pkg nftables && has_pkg krb5-user
}
phase_2() {
  CURRENT_STEP="2. Csomagok"
  local pkgs=(samba samba-dsdb-modules acl attr ldb-tools krb5-user krb5-config
              winbind smbclient chrony nftables bind9-dnsutils python3 ca-certificates)
  local opt
  for opt in samba-ad-dc samba-ad-provision samba-vfs-modules; do
    if apt-cache show "$opt" >/dev/null 2>&1; then pkgs+=("$opt"); fi
  done

  run "Csomaglista frissítése" apt-get update -qq
  run "Csomagok telepítése" env DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    -o Dpkg::Options::=--force-confold "${pkgs[@]}"
}

# --- 3. Chrony ---------------------------------------------------------------
title_3="Chrony (NTP időszinkron és ntp_signd)"
info_3="Beállítja a Chrony NTP forrásait, a LAN elérését ($LAN_SUBNET) és az ntp_signd socketet."
done_3() {
  systemctl is-active --quiet chrony &&
    grep -Eq "^[[:space:]]*allow[[:space:]]+${LAN_SUBNET}" /etc/chrony/chrony.conf 2>/dev/null
}
phase_3() {
  CURRENT_STEP="3. Chrony"
  backup_once /etc/chrony/chrony.conf
  local pool
  {
    for pool in "${NTP_POOLS[@]}"; do echo "pool ${pool} iburst"; done
    cat <<EOF

driftfile /var/lib/chrony/chrony.drift
makestep 1.0 3
rtcsync

allow ${LAN_SUBNET}
ntpsigndsocket /var/lib/samba/ntp_signd

logdir /var/log/chrony
EOF
  } > /etc/chrony/chrony.conf
  ok "/etc/chrony/chrony.conf megírva"

  run "Chrony engedélyezése" systemctl enable chrony
  run "Chrony újraindítása" systemctl restart chrony
  chronyc waitsync 20 0 0 1 >/dev/null 2>&1 && ok "Chrony szinkronban" || warn "Chrony még nem szinkronizált (NTP elérhető?)"
}

# --- 4. Samba AD Provision ---------------------------------------------------
title_4="Samba AD DC provisioning és keményítés ($REALM_UPPER)"
info_4="Létrehozza az AD tartományt ($REALM_UPPER/$NETBIOS_UPPER), beállítja az smb.conf-ot és ellenőrzi a KDC-t."
done_4() {
  [ -f /var/lib/samba/private/sam.ldb ] && systemctl is-active --quiet samba-ad-dc
}
phase_4() {
  CURRENT_STEP="4. Samba AD Provision"
  validate_all_inputs

  systemctl disable --now smbd nmbd winbind 2>/dev/null || true
  systemctl mask smbd nmbd winbind

  if [ -f /var/lib/samba/private/sam.ldb ]; then
    warn "Már létezik AD adatbázis — provisioning kihagyva."
    [ -f /etc/krb5.conf ] || cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
  else
    backup_once /etc/samba/smb.conf
    backup_once /etc/krb5.conf
    rm -f /etc/samba/smb.conf /etc/krb5.conf

    # A jelszó környezeti változóként adódik át (nem argumentumként, nem logolva).
    # Megjegyzés: a samba-tool --adminpass kapcsolója a provisioning idejére
    # látszik a process-listában; egyfelhasználós, zárt adminisztrátori gépen
    # ez elfogadható kockázat.
    export SAMBA_ADMIN_PASS="$AD_ADMIN_PASS" REALM_UPPER NETBIOS_UPPER
    run "samba-tool domain provision ($REALM_UPPER)" \
      bash -o pipefail -c 'samba-tool domain provision --use-rfc2307 --realm="$REALM_UPPER" --domain="$NETBIOS_UPPER" --server-role=dc --dns-backend=SAMBA_INTERNAL --adminpass="$SAMBA_ADMIN_PASS" 2>&1 | sed -E "s/(Admin password:[[:space:]]*).*/\1********/"'
    unset SAMBA_ADMIN_PASS

    cp /var/lib/samba/private/krb5.conf /etc/krb5.conf
    ok "/etc/krb5.conf másolva"
  fi

  run "smb.conf [global] keményítése" \
    env SMB_CONF=/etc/samba/smb.conf DNS_FORWARDER="$DNS_FORWARDER" SMB_MIN_PROTOCOL="$SMB_MIN_PROTOCOL" SMB_ENCRYPT="$SMB_ENCRYPT" \
    python3 - <<'PY'
import os, re
path = os.environ["SMB_CONF"]
desired = [
    ("dns forwarder",                   os.environ["DNS_FORWARDER"]),
    ("server min protocol",             os.environ["SMB_MIN_PROTOCOL"]),
    ("smb encrypt",                     os.environ["SMB_ENCRYPT"]),
    ("ldap server require strong auth", "yes"),
    ("tls enabled",                     "yes"),
]
want = dict(desired)
lines = open(path, encoding="utf-8").read().splitlines()
out, seen, in_global = [], set(), False

def flush():
    for k, v in desired:
        if k not in seen:
            out.append(f"\t{k} = {v}")
            seen.add(k)

for line in lines:
    s = line.strip()
    m = re.match(r"^\[(.+)\]$", s)
    if m:
        if in_global:
            flush()
        in_global = m.group(1).strip().lower() == "global"
        out.append(line)
        continue
    if in_global and s and s[0] not in "#;" and "=" in s:
        k = re.sub(r"\s+", " ", s.split("=", 1)[0].strip().lower())
        if k in want:
            if k not in seen:
                out.append(f"\t{k} = {want[k]}")
                seen.add(k)
            continue
    out.append(line)
if in_global:
    flush()
open(path, "w", encoding="utf-8").write("\n".join(out) + "\n")
PY
  assert "smb.conf szintaxis (testparm -s)" testparm -s

  systemctl unmask samba-ad-dc
  run "samba-ad-dc engedélyezése" systemctl enable samba-ad-dc
  run "samba-ad-dc újraindítása" systemctl restart samba-ad-dc

  retry 30 2 env DC_FQDN="$DC_FQDN" bash -c 'host -t A "$DC_FQDN" 127.0.0.1 >/dev/null' \
    || die "A Samba belső DNS nem válaszol 127.0.0.1-en."
  ok "Samba belső DNS válaszol"

  set_resolv "$DC_IP"
  ok "resolv.conf -> $DC_IP"

  if retry 20 1 test -d /var/lib/samba/ntp_signd; then
    chown root:_chrony /var/lib/samba/ntp_signd
    chmod 750 /var/lib/samba/ntp_signd
    run "Chrony újraindítása (ntp_signd)" systemctl restart chrony
  else
    warn "ntp_signd könyvtár még nem jelent meg"
  fi

  ensure_kerberos || die "kinit sikertelen"
  assert "samba-tool domain info" bash -c "samba-tool domain info 127.0.0.1 | grep -qi 'Domain'"
}

# Kerberos jegy (TGT) biztosítása. A 4. fázis után, és minden Kerberos-t
# használó fázis előtt hívandó, így a --from indítás is működik.
ensure_kerberos() {
  if klist >/dev/null 2>&1; then
    return 0
  fi
  # A jelszó exportált környezeti változóként adódik át, nem argumentumként.
  export AD_ADMIN_PASS REALM_UPPER
  retry 15 2 bash -c \
    'printf "%s\n" "$AD_ADMIN_PASS" | kinit "Administrator@${REALM_UPPER}" >/dev/null 2>&1'
}

# --- 5. Reverse DNS ----------------------------------------------------------
title_5="Reverse DNS zóna ($REV_ZONE) és PTR / SRV rekordok"
info_5="Létrehozza a reverse zónát és a PTR rekordot, majd ellenőrzi az A, PTR és SRV rekordokat."
done_5() {
  host -t A "$DC_FQDN" "$DC_IP" >/dev/null 2>&1 &&
    host "$DC_IP" "$DC_IP" 2>/dev/null | grep -qi "$DC_FQDN" &&
    host -t SRV "_ldap._tcp.${DOMAIN_LOWER}" "$DC_IP" 2>/dev/null | grep -qi "$DC_FQDN"
}
phase_5() {
  CURRENT_STEP="5. Reverse DNS"
  local zones ptr_out
  ensure_kerberos || die "kinit sikertelen (5. fázis)"
  zones=$(samba-tool dns zonelist "$DC_FQDN" -k yes 2>/dev/null || true)
  if contains_str "$zones" "$REV_ZONE"; then
    ok "Reverse zóna már létezik: $REV_ZONE"
  else
    run "Reverse zóna létrehozása ($REV_ZONE)" samba-tool dns zonecreate "$DC_FQDN" "$REV_ZONE" -k yes
  fi

  ptr_out=$(samba-tool dns query "$DC_FQDN" "$REV_ZONE" "$REV_PTR_NAME" PTR -k yes 2>/dev/null || true)
  if contains_str "$ptr_out" "$DC_FQDN"; then
    ok "PTR már létezik: ${REV_PTR_NAME}.${REV_ZONE}"
  else
    run "PTR rekord felvétele (${REV_PTR_NAME}.${REV_ZONE})" samba-tool dns add "$DC_FQDN" "$REV_ZONE" "$REV_PTR_NAME" PTR "$DC_FQDN" -k yes
  fi

  samba_dnsupdate --use-samba-tool >> "$LOG" 2>&1 || warn "samba_dnsupdate figyelmeztetést jelzett"

  retry 15 2 env DC_FQDN="$DC_FQDN" DC_IP="$DC_IP" bash -c 'host -t A "$DC_FQDN" | grep -qw "$DC_IP"' && ok "A rekord: $DC_FQDN -> $DC_IP" || die "DNS A rekord hiba"
  retry 15 2 env DC_FQDN="$DC_FQDN" DC_IP="$DC_IP" bash -c 'host "$DC_IP" | grep -qi "$DC_FQDN"' && ok "PTR rekord: $DC_IP -> $DC_FQDN" || die "DNS PTR hiba"
  retry 15 2 env DC_FQDN="$DC_FQDN" DOMAIN_LOWER="$DOMAIN_LOWER" bash -c 'host -t SRV "_ldap._tcp.${DOMAIN_LOWER}" | grep -qi "$DC_FQDN"' && ok "SRV rekord: _ldap._tcp.${DOMAIN_LOWER}" || die "DNS SRV rekord hiba"
}

# --- 6. nftables -------------------------------------------------------------
title_6="nftables tűzfal szabálykészlet ($LAN_SUBNET)"
info_6="Beállítja és betölti az /etc/nftables.conf szabálykészletet a LAN alhálózatra."
done_6() {
  systemctl is-active --quiet nftables &&
    systemctl is-enabled --quiet nftables &&
    nft list ruleset 2>/dev/null | grep -qF "49152-65535"
}
phase_6() {
  CURRENT_STEP="6. nftables"
  apply_nftables_config
}

# --- 7. Végső ellenőrzés ----------------------------------------------------
title_7="Végső adatbázis-, megosztás- és szolgáltatás-ellenőrzés"
info_7="Ellenőrzi a Samba AD adatbázist, SYSVOL/NETLOGON elérést és a kulcsszolgáltatásokat."
done_7() { return 1; }
phase_7() {
  CURRENT_STEP="7. Végső ellenőrzés"
  ensure_kerberos || die "kinit sikertelen (7. fázis)"
  samba-tool dbcheck --cross-ncs >> "$LOG" 2>&1 && ok "samba-tool dbcheck --cross-ncs: OK" || die "dbcheck hibát jelzett"
  samba-tool ntacl sysvolcheck >> "$LOG" 2>&1 && ok "samba-tool ntacl sysvolcheck: OK" || warn "sysvolcheck eltérést jelzett"

  retry 10 2 smbclient "//${DC_FQDN}/netlogon" -k -c 'ls' && ok "smbclient //${DC_FQDN}/netlogon (Kerberos): OK" || die "NETLOGON nem érhető el"

  local svc
  for svc in samba-ad-dc chrony nftables systemd-networkd; do
    assert "$svc aktív" systemctl is-active --quiet "$svc"
    assert "$svc engedélyezett" systemctl is-enabled --quiet "$svc"
  done

  dpkg-query -W -f='  ${Package} ${Version}\n' samba chrony nftables krb5-user 2>/dev/null >> "$LOG" || true
  samba --version 2>/dev/null | sed 's/^/  samba: /' >> "$LOG" || true
}

# --- 8. Rendszeres mentés (samba-tool domain backup online) ------------------
title_8="Rendszeres AD-mentés (samba-tool domain backup online, időzítővel)"
info_8="Napi időzített mentést állít be (systemd timer), törli a megőrzési idő utáni mentéseket, és lefuttat egy azonnali mentést ellenőrzésképpen."
done_8() {
  systemctl is-enabled --quiet samba-ad-backup.timer 2>/dev/null &&
    systemctl is-active --quiet samba-ad-backup.timer
}
phase_8() {
  CURRENT_STEP="8. Mentés"
  command -v samba-tool >/dev/null || die "samba-tool nem található."
  [[ $BACKUP_KEEP_DAYS =~ ^[0-9]+$ ]] && (( BACKUP_KEEP_DAYS >= 1 )) \
    || die "Érvénytelen BACKUP_KEEP_DAYS: $BACKUP_KEEP_DAYS (egész szám, >= 1)"

  mkdir -p "$BACKUP_DIR"
  chown root:root "$BACKUP_DIR"
  chmod 700 "$BACKUP_DIR"

  cat > /etc/default/samba-ad-backup <<EOF
# Generálta: samba_ad_dc_install_interactive.sh
BACKUP_DIR="${BACKUP_DIR}"
BACKUP_KEEP_DAYS="${BACKUP_KEEP_DAYS}"
EOF
  chmod 600 /etc/default/samba-ad-backup

  cat > /usr/local/sbin/samba-ad-backup.sh <<'SH'
#!/usr/bin/env bash
# Samba AD DC online mentés. Generálta: samba_ad_dc_install_interactive.sh
# Lépések: samba-tool domain backup online -> ideiglenes könyvtár -> tömörítés
#          ellenőrzése -> SHA-256 összeg -> végleges helyre mozgatás ->
#          a BACKUP_KEEP_DAYS napnál régebbi mentések törlése.
set -Eeuo pipefail
umask 077
# shellcheck disable=SC1091
. /etc/default/samba-ad-backup

log() { logger -t samba-ad-backup -- "$*"; printf '%s %s\n' "$(date '+%F %T')" "$*"; }

mkdir -p "$BACKUP_DIR"
TMP=$(mktemp -d "$BACKUP_DIR/.tmp.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

log "Mentés indítása -> $BACKUP_DIR"
samba-tool domain backup online --targetdir="$TMP" >/dev/null

shopt -s nullglob
files=("$TMP"/samba-backup-*.tar.bz2)
if (( ${#files[@]} != 1 )); then
  log "HIBA: a mentésfájl nem jött létre"
  exit 1
fi
if ! tar -tjf "${files[0]}" >/dev/null; then
  log "HIBA: a mentés tömörítése sérült"
  exit 1
fi

dest="$BACKUP_DIR/$(basename "${files[0]}")"
if [ -e "$dest" ]; then
  log "HIBA: a célfájl már létezik: $dest"
  exit 1
fi
mv "${files[0]}" "$dest"
sha256sum "$dest" > "$dest.sha256"
chmod 600 "$dest" "$dest.sha256"
log "Mentés kész: $dest ($(du -h "$dest" | cut -f1))"

while IFS= read -r old; do
  log "Régi mentés törölve: $old"
done < <(find "$BACKUP_DIR" -maxdepth 1 -type f \
           \( -name 'samba-backup-*.tar.bz2' -o -name 'samba-backup-*.tar.bz2.sha256' \) \
           -mtime +"$BACKUP_KEEP_DAYS" -print -delete)
SH
  chmod 755 /usr/local/sbin/samba-ad-backup.sh

  cat > /etc/systemd/system/samba-ad-backup.service <<EOF
# Generálta: samba_ad_dc_install_interactive.sh
[Unit]
Description=Samba AD DC online mentés
After=samba-ad-dc.service
Requires=samba-ad-dc.service

[Service]
Type=oneshot
EnvironmentFile=-/etc/default/samba-ad-backup
ExecStart=/usr/local/sbin/samba-ad-backup.sh
Nice=10
IOSchedulingClass=idle
EOF

  cat > /etc/systemd/system/samba-ad-backup.timer <<EOF
# Generálta: samba_ad_dc_install_interactive.sh
[Unit]
Description=Napi Samba AD DC mentés

[Timer]
OnCalendar=${BACKUP_TIMER}
RandomizedDelaySec=300
Persistent=true

[Install]
WantedBy=timers.target
EOF

  run "systemd újratöltése (mentés)" systemctl daemon-reload
  run "Mentési időzítő engedélyezése" systemctl enable --now samba-ad-backup.timer
  run "Első mentés futtatása (ellenőrzés)" systemctl start samba-ad-backup.service
  ls "$BACKUP_DIR"/samba-backup-*.tar.bz2 >/dev/null 2>&1 || die "Az első mentés nem hozott létre fájlt."
  ok "Mentések: $BACKUP_DIR (megőrzés: ${BACKUP_KEEP_DAYS} nap, időzítés: ${BACKUP_TIMER})"
  warn "A mentés titkos kulcsokat és jelszóhasheket tartalmaz: tárold titkosítva, a gépen kívül is."
}

# --- Fázis-megerősítés és összegzés -----------------------------------------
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
    log ASK "$n. fázis, válasz: '${ans:-$def}'"
    case "${ans:-$def}" in
      f|F|i|I) return 0 ;;
      k|K|s|S) return 1 ;;
      r|R) printf '  %s\n' "${!info}" > /dev/tty ;;
      q|Q) say "Kilépés."; summary; exit 0 ;;
      *) echo "  Nem értem: $ans" > /dev/tty ;;
    esac
  done
}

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
  interactive_setup

  phase_0
  RESULTS+=("✔ 0. ${title_0}: lefutott")

  local n title info
  for n in $(seq 1 "$TOTAL"); do
    title="title_$n" info="info_$n"
    if [ "$n" -lt "$FROM" ]; then
      RESULTS+=("– $n. ${!title}: átugorva (--from)")
      continue
    fi
    printf '\n%s[%d/%d] %s%s\n  %s\n' "$C" "$n" "$TOTAL" "${!title}" "$R" "${!info}"
    log STEP "[$n/$TOTAL] ${!title}"
    if ask "$n"; then
      "phase_$n"
      RESULTS+=("✔ $n. ${!title}: lefutott")
    else
      warn "Kihagyva"
      RESULTS+=("– $n. ${!title}: kihagyva")
    fi
  done

  summary
  say "Kész. Kliensek DNS: $DC_IP | NTP: $DC_IP"
}

main
