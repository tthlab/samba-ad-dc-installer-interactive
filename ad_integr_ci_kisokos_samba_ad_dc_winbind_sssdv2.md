# Linux + Samba AD DC Integrációs Kisokos (Rendszergazdai Puskás)

Gyorsreferencia vegyes, de kizárólag Linux kliensekkel és szerverekkel működő **Samba AD DC** környezethez.

## 1. Architektúra: Melyik gépre mi való?

| Szerepkör | Ajánlott stack | Miért? | 
| ----- | ----- | ----- | 
| **Samba AD DC** | Samba AD DC | Címtár, Kerberos KDC, LDAP, DNS (`SRV` rekordok). Ne fusson rajta fájlmegosztás. | 
| **Kubuntu / Linux munkaállomás** | `realmd` + `SSSD` | Gyors beüzemelés, jó offline cache, `displayName` (GECOS) támogatás, `realm permit`. | 
| **Member fájlszerver (SMB)** | `Samba` + `Winbind` | Natív SMB/CIFS ACL-ek. **Ne futtass rajta SSSD-t!** | 

## 2. Fájlszerver (Samba + Winbind): Konzisztens `idmap`

Több member szerver esetén **kerüld az `autorid`-et**. Használj `rid` (ajánlott alap) vagy `ad` (RFC2307) backendet.

### `rid` backend minta (`/etc/samba/smb.conf`)

*Nincs szükség AD séma-karbantartásra, több szerveren is azonos UID/GID-t ad.*

```ini
[global]
   workgroup = FD3S01
   realm = SRV.WORLD
   security = ADS
   kerberos method = secrets and keytab

   winbind use default domain = yes
   winbind refresh tickets = yes

   idmap config * : backend = tdb
   idmap config * : range = 3000-7999

   idmap config FD3S01 : backend = rid
   idmap config FD3S01 : range = 10000-999999
```

*Ellenőrzés:* `testparm`, `net ads testjoin`, `wbinfo -u`, `id <felhasznalo>` (két szerveren azonos UID/GID kell).

## 3. Linux munkaállomás (`realmd` + `SSSD`)

### Ajánlott `/etc/sssd/sssd.conf` (`root:root`, `chmod 600`)

```ini
[sssd]
domains = srv.world
config_file_version = 2
services = nss, pam, ssh, sudo

[nss]
# Kliensoldali memória-cache (mp) - alap: 300 (5 perc)
memcache_timeout = 300

[domain/srv.world]
ad_domain = srv.world
krb5_realm = SRV.WORLD
realmd_tags = manages-system joined-with-adcli
id_provider = ad
auth_provider = ad
access_provider = ad
chpass_provider = ad
sudo_provider = ad

# Felhasználónév és displayName (GECOS)
use_fully_qualified_names = False
fallback_homedir = /home/%u
default_shell = /bin/bash
ldap_user_name = sAMAccountName
ldap_group_name = sAMAccountName
ldap_user_gecos = displayName

# Cache és teljesítmény
cache_credentials = True
krb5_store_password_if_offline = True
enumerate = False
ignore_group_members = False
ldap_id_mapping = True

# Lemezes cache időzítés (mp) - alap: 5400 (90 perc)
entry_cache_timeout = 7200
entry_cache_nowait_percentage = 50

# DNS, gépjelszó és GPO
dyndns_update = True
dyndns_refresh_interval = 43200
dyndns_ttl = 3600
ad_maximum_machine_account_password_age = 30
ldap_referrals = False
ad_gpo_access_control = permissive
```

### Ajánlott timeout értékek profil szerint

| Profil | `entry_cache_timeout` (`[domain/...]`) | `memcache_timeout` (`[nss]`) | 
| ----- | ----- | ----- | 
| **Általános munkaállomás** | `5400`–`7200` (1,5–2 óra) | `300` (5 perc) | 
| **Laptop / VPN / szakaszos net** | `14400`–`86400` (4–24 óra) | `300`–`600` (5–10 perc) | 
| **Teszt / lab (gyakori váltás)** | `900`–`1800` (15–30 perc) | `60`–`120` (1–2 perc) | 

## 4. `sss_cache` és célzott frissítés

Az `sss_cache` **nem töröl** és **nincs időzítése**: csak *lejártnak jelöli* a bejegyzést, a tényleges frissítés a következő lekérdezéskor (`id`, `getent`) történik.

| Cél | Parancs | 
| ----- | ----- | 
| **Egy felhasználó frissítése** | `sudo sss_cache -u kovacs.peter -d srv.world` | 
| **Egy csoport frissítése** | `sudo sss_cache -g "domain admins" -d srv.world` | 
| **Minden bejegyzés lejáratása** | `sudo sss_cache -E` *(csak végső esetben)* | 
| **Újratöltés kikényszerítése** | `getent passwd kovacs.peter` / `id kovacs.peter` | 
| **Konfig ellenőrzés** | `sudo sssctl config-check` | 
| **Domain státusz** | `sudo sssctl domain-status srv.world` | 

## 5. Gyors hibakeresési checklist

1. **Időszinkron:** `timedatectl status` (Kerberos max. 5 perc eltérést tűr!).
2. **DNS SRV rekordok:** `host -t SRV _ldap._tcp.srv.world` és `host -t SRV _kerberos._tcp.srv.world`.
3. **Kerberos jegy:** `kinit Administrator` majd `klist`.
4. **NSS / `displayName` ellenőrzés:** `getent passwd <felhasznalo>` (a 5. mező a GECOS/`displayName`).
5. **SSSD újraindítás:** `sudo systemctl restart sssd`.

## 6. Telepítési shell szkript (Kubuntu / Ubuntu `realmd` + `SSSD`)

Idempotens, naplózható és védőhálókkal (`set -euo pipefail`, biztonsági mentés, `visudo -c`, `sssctl config-check`) ellátott szkript a munkaállomások tartományba léptetéséhez.

### `join-ad-kubuntu.sh`

```bash
#!/usr/bin/env bash
set -euo pipefail

# --- Konfiguráció (környezetre szabható) ---
AD_DOMAIN="${AD_DOMAIN:-srv.world}"
AD_REALM="${AD_REALM:-SRV.WORLD}"
AD_ADMIN_USER="${AD_ADMIN_USER:-Administrator}"
SUDO_AD_GROUP="${SUDO_AD_GROUP:-domain admins}"
ENTRY_CACHE_TIMEOUT="${ENTRY_CACHE_TIMEOUT:-7200}"
MEMCACHE_TIMEOUT="${MEMCACHE_TIMEOUT:-300}"
LOG_FILE="/var/log/ad-join-kubuntu.log"

log() {
  printf '[%(%Y-%m-%d %H:%M:%S)T] %s\n' -1 "$*" | tee -a "$LOG_FILE"
}

die() {
  log "HIBA: $*"
  exit 1
}

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    die "A szkriptet rootként (sudo) futtasd."
  fi
}

backup_file() {
  local target="$1"
  if [[ -f "$target" ]]; then
    local ts
    ts="$(date +%Y%m%d-%H%M%S)"
    cp -a "$target" "${target}.bak.${ts}"
    log "Biztonsági mentés készült: ${target}.bak.${ts}"
  fi
}

check_prerequisites() {
  log "Előfeltételek ellenőrzése (DNS, realm discover)..."
  command -v realm >/dev/null 2>&1 || true
  if ! host -t SRV "_ldap._tcp.${AD_DOMAIN}" >/dev/null 2>&1; then
    log "FIGYELEM: Az _ldap._tcp.${AD_DOMAIN} SRV rekord nem érhető el. Ellenőrizd a DNS-t (AD DC IP)!"
  fi
}

install_packages() {
  log "Szükséges csomagok telepítése..."
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -y >>"$LOG_FILE" 2>&1
  apt-get install -y --no-install-recommends \
    realmd \
    sssd \
    sssd-tools \
    adcli \
    krb5-user \
    libnss-sss \
    libpam-sss \
    libpam-modules \
    oddjob \
    oddjob-mkhomedir \
    samba-common-bin \
    dnsutils >>"$LOG_FILE" 2>&1
}

is_joined() {
  realm list 2>/dev/null | grep -q "domain-name: ${AD_DOMAIN}"
}

join_domain() {
  if is_joined; then
    log "A gép már belépett a(z) ${AD_DOMAIN} tartományba, join kihagyva."
    return 0
  fi

  log "Tartományi beléptetés indítása (${AD_DOMAIN}, user: ${AD_ADMIN_USER})..."
  realm join --verbose \
    --client-software=sssd \
    --membership-software=adcli \
    --user="${AD_ADMIN_USER}" \
    "${AD_DOMAIN}" | tee -a "$LOG_FILE"
}

configure_sssd() {
  local conf="/etc/sssd/sssd.conf"
  log "SSSD konfiguráció frissítése: ${conf}"
  backup_file "$conf"

  cat >"$conf" <<EOF
[sssd]
domains = ${AD_DOMAIN}
config_file_version = 2
services = nss, pam, ssh, sudo

[nss]
memcache_timeout = ${MEMCACHE_TIMEOUT}

[domain/${AD_DOMAIN}]
ad_domain = ${AD_DOMAIN}
krb5_realm = ${AD_REALM}
realmd_tags = manages-system joined-with-adcli
id_provider = ad
auth_provider = ad
access_provider = ad
chpass_provider = ad
sudo_provider = ad

# Linux kliens név- és displayName (GECOS) beállítások
use_fully_qualified_names = False
fallback_homedir = /home/%u
default_shell = /bin/bash
ldap_user_name = sAMAccountName
ldap_group_name = sAMAccountName
ldap_user_gecos = displayName

# Cache és offline működés
cache_credentials = True
krb5_store_password_if_offline = True
entry_cache_timeout = ${ENTRY_CACHE_TIMEOUT}
entry_cache_nowait_percentage = 50
enumerate = False
ignore_group_members = False
ldap_id_mapping = True

# DNS és gépjelszó-karbantartás
dyndns_update = True
dyndns_refresh_interval = 43200
dyndns_ttl = 3600
ad_maximum_machine_account_password_age = 30
ldap_referrals = False
ad_gpo_access_control = permissive
EOF

  chown root:root "$conf"
  chmod 0600 "$conf"

  sssctl config-check >>"$LOG_FILE" 2>&1 || die "Hibás az sssd.conf szintaxisa!"
}

configure_pam_mkhomedir() {
  log "PAM mkhomedir engedélyezése..."
  if command -v pam-auth-update >/dev/null 2>&1; then
    pam-auth-update --enable mkhomedir >>"$LOG_FILE" 2>&1 || true
  fi
}

configure_sudoers() {
  local sudo_file="/etc/sudoers.d/ad-admins"
  local escaped_group
  escaped_group="$(printf '%s' "$SUDO_AD_GROUP" | sed 's/ /\\ /g')"

  log "Sudoers szabály írása (${sudo_file}) a(z) '${SUDO_AD_GROUP}' csoportra..."
  cat >"${sudo_file}.tmp" <<EOF
%${escaped_group} ALL=(ALL:ALL) ALL
EOF
  chmod 0440 "${sudo_file}.tmp"
  visudo -cf "${sudo_file}.tmp" >>"$LOG_FILE" 2>&1 || die "Hibás sudoers szintaxis!"
  mv "${sudo_file}.tmp" "$sudo_file"
}

restart_and_verify() {
  log "SSSD újraindítása és cache frissítése..."
  systemctl enable --now sssd >>"$LOG_FILE" 2>&1
  systemctl restart sssd
  sss_cache -E || true

  systemctl is-active --quiet sssd || die "Az SSSD szolgáltatás nem aktív!"
  realm list | tee -a "$LOG_FILE"
  log "Sikeres befejezés. Teszteld: id <ad_user> és getent passwd <ad_user>"
}

main() {
  require_root
  touch "$LOG_FILE"
  chmod 0600 "$LOG_FILE"
  check_prerequisites
  install_packages
  join_domain
  configure_sssd
  configure_pam_mkhomedir
  configure_sudoers
  restart_and_verify
}

main "$@"
```

### Főbb tervezési elvek

* **`set -euo pipefail`:** Megállítja a szkriptet hibás parancsnál, nem definiált változónál vagy pipe-hibánál.
* **Környezeti változók (`${VAR:-default}`):** Egyetlen szkript használható teszt- és éles tartományhoz is (pl. `sudo AD_DOMAIN=corp.local AD_REALM=CORP.LOCAL ./join-ad-kubuntu.sh`).
* **`backup_file` + időbélyeg:** Felülírás előtt elmenti a korábbi `sssd.conf`-ot, hogy bármikor vissza lehessen lépni.
* **`visudo -cf` ideiglenes fájlra:** Soha nem ír ellenőrizetlen `sudoers` szabályt közvetlenül éles helyre.
* **Tiszta kliens stack:** A munkaállomáson nincs `winbind`; az SMB fájlszerverre külön szerepkör/szkript való.

### Futtatás és ellenőrzés

```bash
chmod +x join-ad-kubuntu.sh
sudo ./join-ad-kubuntu.sh
getent passwd kovacs.peter   # GECOS mező: displayName
id kovacs.peter
sudo -l -U kovacs.peter
```