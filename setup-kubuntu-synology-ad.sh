#!/usr/bin/env bash
# ==============================================================================
# Synology DSM 7.4 (AD) + Kubuntu 26.04 LTS Kliens Automatizált Telepítő Szkript
# Funkciók:
#   - Chrony NTP szinkronizáció a Synology NAS-hoz
#   - Tartományba léptetés (realmd / SSSD / adcli)
#   - Kerberos (FILE ccache) beállítása
#   - pam_mount konfiguráció (Saját Home + Közös + Csoport-specifikus megosztások)
#   - XDG alapértelmezett mappák átirányítása a kvótázott NAS tárhelyre
# ==============================================================================

set -euo pipefail

# --- 1. KONFIGURÁCIÓS VÁLTOZÓK (EZEKET MÓDOSÍTSD A SAJÁT KÖRNYEZETEDRE!) ---
DOMAIN_LOWER="tartomany.local"
DOMAIN_UPPER="TARTOMANY.LOCAL"
NAS_FQDN="nas.tartomany.local"
NAS_IP="192.168.10.10"
AD_ADMIN_USER="Administrator"

# Megosztások nevei a Synology NAS-on
SHARE_COMMON="kozos"
SHARE_GROUP="penzugy"
AD_GROUP_NAME="penzugy_csoport"

# XDG mappák átirányítása a NAS Saját Tárhelyre (true / false)
ENABLE_XDG_REDIRECT=true
# Magyar Kubuntu esetén: ("Dokumentumok" "Letöltések" "Képek" "Videók" "Zenék")
# Angol Kubuntu esetén: ("Documents" "Downloads" "Pictures" "Videos" "Music")
XDG_DIRS=("Dokumentumok" "Letöltések" "Képek" "Videók" "Zenék")

# --- SZÍNEK ÉS SEGÉDFÜGGVÉNYEK ---
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

log_info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
log_warn()  { echo -e "${YELLOW}[FIGYELEM]${NC} $1"; }
log_error() { echo -e "${RED}[HIBA]${NC} $1"; exit 1; }

# --- ROOT JOGOSULTSÁG ELLENŐRZÉSE ---
if [[ $EUID -ne 0 ]]; then
   log_error "Ezt a szkriptet root jogosultsággal kell futtatni! Használd: sudo bash $0"
fi

log_info "Kubuntu 26.04 LTS -> Synology AD ($DOMAIN_UPPER) telepítés indítása..."

# --- 2. DNS ÉS HÁLÓZATI ELŐELLENŐRZÉS ---
log_info "DNS feloldás ellenőrzése ($NAS_FQDN -> $NAS_IP)..."
if ! getent hosts "$NAS_FQDN" > /dev/null 2>&1; then
    log_warn "A $NAS_FQDN név nem oldható fel DNS-ből! Ellenőrizd, hogy a kliens DNS szervere a $NAS_IP-re mutat-e."
    read -p "Szeretnéd folytatni ennek ellenére? (i/n): " cont
    [[ "$cont" != "i" && "$cont" != "I" ]] && exit 1
fi

# --- 3. SZÜKSÉGES CSOMAGOK TELEPÍTÉSE ---
log_info "Csomaglista frissítése és szükséges csomagok telepítése (non-interactive)..."
export DEBIAN_FRONTEND=noninteractive

# Kerberos előrekonfigurálása, hogy ne kérdezzen rá interaktívan
echo "krb5-config krb5-config/default_realm string $DOMAIN_UPPER" | debconf-set-selections
echo "krb5-config krb5-config/kerberos_servers string $NAS_FQDN" | debconf-set-selections
echo "krb5-config krb5-config/admin_server string $NAS_FQDN" | debconf-set-selections

apt-get update -qq
apt-get install -y -qq     chrony realmd sssd sssd-tools libnss-sss libpam-sss adcli     samba-common-bin oddjob oddjob-mkhomedir packagekit     krb5-user libpam-mount cifs-utils keyutils dnsutils

# --- 4. CHRONY IDŐSZINKRONIZÁCIÓ BEÁLLÍTÁSA ---
log_info "Chrony NTP szinkronizáció beállítása a Synology NAS-hoz ($NAS_IP)..."
mkdir -p /etc/chrony/conf.d
cat << EOF > /etc/chrony/conf.d/synology-ad.conf
# Synology AD tartományvezérlő mint elsődleges NTP forrás
server ${NAS_IP} iburst prefer

# Ha az óraeltérés nagyobb mint 1 másodperc, az első 3 frissítéskor ugrással javítja
makestep 1.0 3
EOF

systemctl enable --now chrony
systemctl restart chrony
chronyc makestep > /dev/null 2>&1 || true

# --- 5. KERBEROS KONFIGURÁLÁSA ---
log_info "Kerberos (/etc/krb5.conf) konfigurálása..."
[[ -f /etc/krb5.conf ]] && cp /etc/krb5.conf "/etc/krb5.conf.bak.$(date +%F_%H%M%S)"

cat << EOF > /etc/krb5.conf
[libdefaults]
    default_realm = ${DOMAIN_UPPER}
    dns_lookup_realm = false
    dns_lookup_kdc = true
    ticket_lifetime = 24h
    renew_lifetime = 7d
    forwardable = true
    rdns = false
    default_ccache_name = FILE:/tmp/krb5cc_%{uid}

[realms]
    ${DOMAIN_UPPER} = {
        kdc = ${NAS_FQDN}
        admin_server = ${NAS_FQDN}
    }

[domain_realm]
    .${DOMAIN_LOWER} = ${DOMAIN_UPPER}
    ${DOMAIN_LOWER} = ${DOMAIN_UPPER}
EOF

# --- 6. TARTOMÁNYBA LÉPTETÉS (REALM JOIN) ---
if realm list | grep -qi "$DOMAIN_LOWER"; then
    log_info "A gép már tagja a(z) $DOMAIN_LOWER tartománynak. Lépés kihagyva."
else
    log_info "Tartományba léptetés indítása ($DOMAIN_LOWER)..."
    echo -e "${YELLOW}Add meg a tartományi rendszergazda ($AD_ADMIN_USER@$DOMAIN_UPPER) jelszavát:${NC}"
    realm join --user="$AD_ADMIN_USER" "$DOMAIN_LOWER"
fi

# --- 7. SSSD FINOMHANGOLÁSA ---
log_info "SSSD (/etc/sssd/sssd.conf) konfigurálása..."
[[ -f /etc/sssd/sssd.conf ]] && cp /etc/sssd/sssd.conf "/etc/sssd/sssd.conf.bak.$(date +%F_%H%M%S)"

cat << EOF > /etc/sssd/sssd.conf
[sssd]
domains = ${DOMAIN_LOWER}
config_file_version = 2
services = nss, pam

[domain/${DOMAIN_LOWER}]
default_shell = /bin/bash
krb5_store_password_if_offline = True
cache_credentials = True
krb5_realm = ${DOMAIN_UPPER}
realmd_tags = manages-system joined-with-adcli
id_provider = ad
fallback_homedir = /home/%u
ad_domain = ${DOMAIN_LOWER}
use_fully_qualified_names = False
ldap_id_mapping = True
access_provider = ad
EOF

chmod 600 /etc/sssd/sssd.conf
systemctl restart sssd

# --- 8. PAM_MKHOMEDIR ENGEDÉLYEZÉSE ---
log_info "Automatikus helyi profilváz létrehozás (pam_mkhomedir) engedélyezése..."
pam-auth-update --enable mkhomedir

# --- 9. PAM_MOUNT KONFIGURÁLÁSA (HOME + MEGOSZTÁSOK) ---
log_info "pam_mount (/etc/security/pam_mount.conf.xml) konfigurálása..."
[[ -f /etc/security/pam_mount.conf.xml ]] && cp /etc/security/pam_mount.conf.xml "/etc/security/pam_mount.conf.xml.bak.$(date +%F_%H%M%S)"

cat << EOF > /etc/security/pam_mount.conf.xml
<?xml version="1.0" encoding="utf-8" ?>
<!DOCTYPE pam_mount SYSTEM "pam_mount.conf.xml.dtd">
<pam_mount>

    <debug enable="0" />

    <luserconf name=".pam_mount.conf.xml" />
    <mntoptions allow="nosuid,nodev,loop,encryption,fsck,nonempty,allow_root,allow_other,sec,cruid,uid,gid,vers,iocharset,file_mode,dir_mode,noserverino,mfsymlinks" />
    <mntoptions require="nosuid,nodev" />

    <!-- 1. FELHASZNÁLÓ SAJÁT HOME MAPPÁJA (Synology 'home' dinamikus megosztás kvótával) -->
    <volume fstype="cifs"
            server="${NAS_FQDN}"
            path="home"
            mountpoint="/home/%(USER)/Sajat_Tarhely"
            uid="10000-2000000000"
            options="sec=krb5,cruid=%(USERUID),uid=%(USERUID),gid=%(USERGID),vers=3.1.1,iocharset=utf8,file_mode=0700,dir_mode=0700,noserverino,mfsymlinks" />

    <!-- 2. KÖZÖS CÉGES MEGOSZTÁS -->
    <volume fstype="cifs"
            server="${NAS_FQDN}"
            path="${SHARE_COMMON}"
            mountpoint="/media/%(USER)/${SHARE_COMMON}"
            uid="10000-2000000000"
            options="sec=krb5,cruid=%(USERUID),uid=%(USERUID),gid=%(USERGID),vers=3.1.1,iocharset=utf8,file_mode=0770,dir_mode=0770,noserverino,mfsymlinks" />

    <!-- 3. CSOPORT-SPECIFIKUS MEGOSZTÁS -->
    <volume fstype="cifs"
            server="${NAS_FQDN}"
            path="${SHARE_GROUP}"
            mountpoint="/media/%(USER)/${SHARE_GROUP}"
            uid="10000-2000000000"
            sgrp="${AD_GROUP_NAME}"
            options="sec=krb5,cruid=%(USERUID),uid=%(USERUID),gid=%(USERGID),vers=3.1.1,iocharset=utf8,file_mode=0770,dir_mode=0770,noserverino,mfsymlinks" />

    <cifsmount>mount -t cifs //%(SERVER)/%(VOLUME) %(MNTPT) -o %(OPTIONS)</cifsmount>
    <umount>umount %(MNTPT)</umount>

    <mkmountpoint enable="1" remove="true" />

</pam_mount>
EOF

# --- 10. PAM SESSION SORREND ELLENŐRZÉSE ---
log_info "PAM modulok sorrendjének ellenőrzése (/etc/pam.d/common-session)..."
if grep -q "pam_mount.so" /etc/pam.d/common-session && grep -q "pam_sss.so" /etc/pam.d/common-session; then
    SSS_LINE=$(grep -n "pam_sss.so" /etc/pam.d/common-session | head -n1 | cut -d: -f1)
    MOUNT_LINE=$(grep -n "pam_mount.so" /etc/pam.d/common-session | head -n1 | cut -d: -f1)
    if [[ "$MOUNT_LINE" -lt "$SSS_LINE" ]]; then
        log_warn "A pam_mount.so előrébb van, mint a pam_sss.so! Automatikus javítás..."
        sed -i '/pam_mount.so/d' /etc/pam.d/common-session
        echo "session optional                        pam_mount.so" >> /etc/pam.d/common-session
    fi
fi

# --- 11. XDG MAPPÁK ÁTIRÁNYÍTÁSA (OPCIONÁLIS) ---
if [[ "$ENABLE_XDG_REDIRECT" == "true" ]]; then
    log_info "XDG alapértelmezett mappák átirányító szkriptjének létrehozása..."
    DIRS_STR="${XDG_DIRS[*]}"
    cat << EOF > /etc/profile.d/nas-xdg-dirs.sh
# Csak tartományi felhasználóknál (UID >= 10000) fut le
if [ "\$(id -u)" -ge 10000 ] && [ -d "\$HOME/Sajat_Tarhely" ]; then
    for dir in ${DIRS_STR}; do
        mkdir -p "\$HOME/Sajat_Tarhely/\$dir"
        if [ -d "\$HOME/\$dir" ] && [ ! -L "\$HOME/\$dir" ]; then
            rmdir "\$HOME/\$dir" 2>/dev/null
        fi
        if [ ! -e "\$HOME/\$dir" ]; then
            ln -s "\$HOME/Sajat_Tarhely/\$dir" "\$HOME/\$dir"
        fi
    done
fi
EOF
    chmod +x /etc/profile.d/nas-xdg-dirs.sh
fi

log_info "=================================================================="
log_info "A telepítés és konfiguráció sikeresen befejeződött!"
log_info "Indítsd újra a gépet (sudo reboot), majd lépj be egy AD fiókkal."
log_info "Ellenőrzés belépés után: chronyc tracking && klist && df -h ~/Sajat_Tarhely"
log_info "=================================================================="
