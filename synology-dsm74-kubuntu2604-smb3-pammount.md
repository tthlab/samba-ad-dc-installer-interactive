# Synology DSM 7.4 Active Directory + Kubuntu 26.04 LTS (SMB3 + Kerberos + pam_mount) Telepítési és Konfigurációs Útmutató

Ez a dokumentum egy teljes körű, reprodukálható, éles környezetre tervezett technikai leírás arról, hogyan csatlakoztass **Kubuntu 26.04 LTS** munkaállomásokat egy **Synology DSM 7.4** alapú önálló Active Directory tartományvezérlőhöz (**Synology Directory Server**), és hogyan állíts be automatikus, jelszómentes **SMB3.1.1 + Kerberos (`sec=krb5`)** hálózati meghajtó-csatolást **`pam_mount`** segítségével.

---

## 0. Architektúra és előfeltételek

### Környezeti paraméterek (példa értékek – cseréld a sajátodra!)
* **Tartomány (Realm):** `TARTOMANY.LOCAL` (kisbetűsen: `tartomany.local`)
* **NetBIOS tartománynév:** `TARTOMANY`
* **Synology NAS FQDN (Tartományvezérlő + Fájlszerver):** `nas.tartomany.local`
* **Synology NAS fix IP-cím:** `192.168.10.10`
* **Kliens operációs rendszer:** Kubuntu 26.04 LTS (max. 20 munkaállomás, Windows kliens nincs)
* **Megosztások a NAS-on:**
  * `kozos` (minden tartományi felhasználónak)
  * `penzugy` (csak a `penzugy_csoport` AD csoport tagjainak)

### Kritikus alapelvek a reprodukálhatósághoz
1. **Időszinkron (NTP):** A Kerberos hitelesítés 5 percnél nagyobb időeltérés esetén azonnal meghiúsul. A Synology NAS és minden Kubuntu kliens ugyanarról az NTP forrásról (vagy a kliensek közvetlenül a NAS-ról) szinkronizáljon.
2. **Névfeloldás (DNS):** A kliensek elsődleges és kizárólagos DNS-szervere a Synology Directory Server (`192.168.10.10`) legyen. Ne adj meg külső DNS-t (pl. `8.8.8.8`) másodlagosként a klienseken, mert az SRV rekordok feloldása elhasal!
3. **FQDN használata:** A Kerberos jegyek (`cifs/nas.tartomany.local`) kizárólag teljes tartománynévvel (FQDN) működnek, IP-címmel nem.

---

## 1. LÉPÉS: Synology DSM 7.4 Oldali Beállítások

### 1.1. Hálózat és DNS ellenőrzése
1. Nyisd meg a **Vezérlőpult > Hálózat > Hálózati csatoló** menüt.
2. Állíts be statikus IPv4 címet a NAS-nak (`192.168.10.10`).
3. A **Vezérlőpult > Hálózat > Általános** fülön:
   * Pipáld be a *DNS-kiszolgáló manuális konfigurálása* opciót.
   * **Előnyben részesített DNS-kiszolgáló:** `127.0.0.1` (vagy `192.168.10.10`).
   * A külső DNS továbbítást (Forwarders) a **DNS Server** csomagon belül állítsd be, ne a NAS hálózati kártyáján!

### 1.2. Synology Directory Server konfigurálása
1. Nyisd meg a **Synology Directory Server** alkalmazást.
2. **Tartomány > Beállítások:**
   * Kapcsold be a **Performance mode** (Teljesítménymód) opciót a gyorsabb kliensoldali beléptetésekhez.
   * Ellenőrizd, hogy a funkcionális szint naprakész legyen.
3. **Felhasználók és csoportok:**
   * Hozd létre a tartományi felhasználókat (pl. `kovacs.janos`) és csoportokat (pl. `penzugy_csoport`).
   * *Tipp Linux kliensekhez:* Ha a felhasználók alapértelmezett parancsértelmezőjét (login shell) központilag szeretnéd kezelni, az SSSD kliensoldalon fogja felülírni `/bin/bash`-re, így az AD-ban nem szükséges külön Unix attribútumokat kézzel kitölteni.

### 1.3. SMB3 és biztonsági beállítások (DSM 7.4)
1. Nyisd meg a **Vezérlőpult > Fájlszolgáltatások > SMB** menüt.
2. Pipáld be az **SMB-szolgáltatás engedélyezése** opciót.
3. Kattints a **Speciális beállítások** gombra:
   * **Maximális SMB protokoll:** `SMB3`
   * **Minimális SMB protokoll:** `SMB2` (az SMB1-et tiltsd le!)
   * **Titkosított átvitel (SMB Encryption):** `Automatikus` vagy `Engedélyezve` (a Kubuntu 26.04 natívan támogatja az AES-128-GCM / AES-256-GCM titkosítást).
   * **Opportunistic Locking engedélyezése:** Bekapcsolva.
   * **SMB2 bérlet (lease) engedélyezése:** Bekapcsolva.
   * **Tartós fogópontok (Durable Handles) engedélyezése:** Bekapcsolva.
   * **Egyéb > NTLMv1 hitelesítés engedélyezése:** **Kikapcsolva** (kizárólag Kerberos / NTLMv2 engedélyezett).
   * **Egyéb > Kiszolgáló aláírása (Server Signing):** `Kötelező` vagy `Kliens által meghatározott`.

### 1.4. Megosztott mappák és AD jogosultságok
1. Nyisd meg a **Vezérlőpult > Megosztott mappa** menüt.
2. Hozd létre a `kozos` és `penzugy` megosztott mappákat (Btrfs fájlrendszeren, engedélyezett adatellenőrző összeggel).
3. Jelöld ki a mappát > **Szerkesztés > Engedélyek**:
   * A bal felső legördülő menüben válts a *Helyi felhasználók*-ról a **Tartományi csoportok** nézetre.
   * A `kozos` mappánál adj *Olvasás/Írás* jogot a `Domain Users` csoportnak.
   * A `penzugy` mappánál adj *Olvasás/Írás* jogot kizárólag a `penzugy_csoport` csoportnak.

---

## 2. LÉPÉS: Kubuntu 26.04 LTS Kliens Előkészítése és Tartományba Léptetése

Minden Kubuntu 26.04 LTS kliensen hajtsd végre az alábbi lépéseket (vagy futtasd le a 4. fejezetben található automatizáló szkriptet).

### 2.1. Hálózati név, DNS és NTP beállítása
```bash
# 1. Állíts be egyedi gépnevet (max. 15 karakter a NetBIOS kompatibilitás miatt!)
sudo hostnamectl set-hostname kubuntu-pc01.tartomany.local

# 2. Ellenőrizd, hogy a DNS kizárólag a Synology NAS-ra mutat-e:
resolvectl status
# Ha nem, a NetworkManagerben állítsd be az IPv4 DNS-t: 192.168.10.10, keresési tartomány: tartomany.local

# 3. Időszinkron beállítása a Synology NAS-ra (systemd-timesyncd)
sudo mkdir -p /etc/systemd/timesyncd.conf.d
cat << 'EOF' | sudo tee /etc/systemd/timesyncd.conf.d/ad-ntp.conf
[Time]
NTP=192.168.10.10
EOF
sudo systemctl restart systemd-timesyncd
timedatectl status
```

### 2.2. Szükséges csomagok telepítése
```bash
sudo apt update
sudo DEBIAN_FRONTEND=noninteractive apt install -y     realmd     sssd     sssd-tools     libnss-sss     libpam-sss     adcli     samba-common-bin     oddjob     oddjob-mkhomedir     packagekit     krb5-user     libpam-mount     cifs-utils     keyutils
```
*(Megjegyzés: Ha a `krb5-user` telepítésekor megkérdezi az alapértelmezett realmot, írd be: `TARTOMANY.LOCAL`.)*

### 2.3. Tartomány felfedezése és csatlakozás (`realm join`)
```bash
# Tartomány ellenőrzése
realm discover tartomany.local

# Csatlakozás a tartományhoz (cseréld az Administrator-t a Synology AD admin felhasználójára)
sudo realm join --verbose -U Administrator tartomany.local
```

### 2.4. Kerberos konfiguráció (`/etc/krb5.conf`)
A Kubuntu 26.04 alapértelmezetten `KEYRING:` alapú jegytárolót használhat, ami bizonyos esetekben megnehezíti a `cifs.upcall` működését bejelentkezéskor. A `FILE:/tmp/krb5cc_%{uid}` formátum 100%-osan reprodukálható és stabil minden belépési módszernél (SDDM grafikus belépés, SSH, `su`).

```bash
cat << 'EOF' | sudo tee /etc/krb5.conf
[libdefaults]
    default_realm = TARTOMANY.LOCAL
    dns_lookup_realm = false
    dns_lookup_kdc = true
    ticket_lifetime = 24h
    renew_lifetime = 7d
    forwardable = true
    rdns = false
    default_ccache_name = FILE:/tmp/krb5cc_%{uid}

[realms]
    TARTOMANY.LOCAL = {
        kdc = nas.tartomany.local
        admin_server = nas.tartomany.local
    }

[domain_realm]
    .tartomany.local = TARTOMANY.LOCAL
    tartomany.local = TARTOMANY.LOCAL
EOF
```

### 2.5. SSSD konfiguráció finomhangolása (`/etc/sssd/sssd.conf`)
Az alábbi konfiguráció biztosítja:
* A felhasználók rövid névvel is beléphetnek (`kovacs.janos` a `kovacs.janos@tartomany.local` helyett).
* Offline gyorsítótárazás (`cache_credentials = True`), hogy a NAS újraindítása alatt is működjön a belépés.
* Automatikus helyi `/home/kovacs.janos` mappa létrehozása.

```bash
cat << 'EOF' | sudo tee /etc/sssd/sssd.conf
[sssd]
domains = tartomany.local
config_file_version = 2
services = nss, pam

[domain/tartomany.local]
default_shell = /bin/bash
krb5_store_password_if_offline = True
cache_credentials = True
krb5_realm = TARTOMANY.LOCAL
realmd_tags = manages-system joined-with-adcli
id_provider = ad
fallback_homedir = /home/%u
ad_domain = tartomany.local
use_fully_qualified_names = False
ldap_id_mapping = True
access_provider = ad
ad_gpo_access_control = permissive
EOF

sudo chmod 600 /etc/sssd/sssd.conf
sudo systemctl restart sssd
```
*(Megjegyzés: Az `ad_gpo_access_control = permissive` azért fontos, mert a Synology Directory Server nem tartalmaz teljes Windows GPO motorokat, így elkerülhető, hogy az SSSD blokkolja a Linuxos belépést hiányzó GPO objektum miatt.)*

---

## 3. LÉPÉS: `pam_mount` Beállítása (SMB3.1.1 + Kerberos Automatikus Csatolás)

### 3.1. Automatikus home könyvtár létrehozás engedélyezése
```bash
sudo pam-auth-update --enable mkhomedir
```

### 3.2. `cifs.upcall` ellenőrzése (`/etc/request-key.conf`)
A `cifs-utils` telepítésekor létrejön a Kerberos feloldó szabály, de érdemes ellenőrizni, hogy szerepel-e a `/etc/request-key.conf` fájlban:
```bash
grep "cifs.spnego" /etc/request-key.conf
```
Elvárt kimenet (ha nincs benne, add hozzá a fájl végéhez):
```text
create  cifs.spnego    * * /usr/sbin/cifs.upcall %k
create  dns_resolver   * * /usr/sbin/cifs.upcall %k
```

### 3.3. A `/etc/security/pam_mount.conf.xml` konfigurálása
Készíts biztonsági mentést az eredeti fájlról, majd hozd létre a tiszta konfigurációt:

```bash
sudo cp /etc/security/pam_mount.conf.xml /etc/security/pam_mount.conf.xml.bak

cat << 'EOF' | sudo tee /etc/security/pam_mount.conf.xml
<?xml version="1.0" encoding="utf-8" ?>
<!DOCTYPE pam_mount SYSTEM "pam_mount.conf.xml.dtd">
<pam_mount>

    <!-- Hibakereséshez állítsd 1-re, éles üzemben 0 -->
    <debug enable="0" />

    <!-- Helyi rendszerfelhasználók kizárása (UID < 10000) -->
    <!-- Az AD felhasználók UID-ja az SSSD id_mapping miatt 10000 felett kezdődik -->
    <luserconf name=".pam_mount.conf.xml" />
    <mntoptions allow="nosuid,nodev,loop,encryption,fsck,nonempty,allow_root,allow_other,sec,cruid,uid,gid,vers,iocharset,file_mode,dir_mode,noserverino" />
    <mntoptions require="nosuid,nodev" />

    <!-- Kilépéskor lecsatolja a meghajtót, akkor is, ha egy folyamat még fogja -->
    <logout wait="2000" hup="yes" term="yes" kill="no" />

    <!-- Üzenetformátum -->
    <msg-authpw>Tartományi jelszó:</msg-authpw>

    <!-- 1. KÖZÖS MEGOSZTÁS (Minden tartományi felhasználónak felcsatolódik) -->
    <volume fstype="cifs"
            server="nas.tartomany.local"
            path="kozos"
            mountpoint="/media/%(USER)/kozos"
            uid="10000-2000000000"
            options="sec=krb5,cruid=%(USERUID),uid=%(USERUID),gid=%(USERGID),vers=3.1.1,iocharset=utf8,noserverino" />

    <!-- 2. CSOPORT SPECIFIKUS MEGOSZTÁS (Csak a penzugy_csoport tagjainak) -->
    <volume fstype="cifs"
            server="nas.tartomany.local"
            path="penzugy"
            mountpoint="/media/%(USER)/penzugy"
            uid="10000-2000000000"
            sgrp="penzugy_csoport"
            options="sec=krb5,cruid=%(USERUID),uid=%(USERUID),gid=%(USERGID),vers=3.1.1,iocharset=utf8,noserverino" />

</pam_mount>
EOF
```

#### Miért így épül fel ez az XML?
* **`uid="10000-2000000000"`**: Megakadályozza, hogy a helyi rendszergazda (pl. `root` vagy a telepítéskor létrehozott helyi admin, akiknek az UID-ja `1000` körüli) bejelentkezésekor a `pam_mount` megpróbáljon Kerberos nélkül csatolni és hibát dobjon.
* **`mountpoint="/media/%(USER)/kozos"`**: Mivel az SSSD-ben `use_fully_qualified_names = False` van beállítva, a `%(USER)` változó a tiszta felhasználónevet (`kovacs.janos`) adja vissza. A `/media/<felhasználó>/` alatti csatolásokat a **KDE Plasma / Dolphin** azonnal megjeleníti a bal oldali *Eszközök / Távoli* sávban.
* **`sec=krb5,cruid=%(USERUID)`**: A kernel CIFS modulja a `/tmp/krb5cc_<UID>` fájlból olvassa ki a belépéskor kapott TGT (Ticket Granting Ticket) jegyet, és automatikusan igényel egy `cifs/nas.tartomany.local` szolgáltatásjegyet.
* **`vers=3.1.1`**: Kikényszeríti az SMB 3.1.1 protokollt (AES-GCM titkosítás, előzetes hitelesítés integritásvédelme).
* **`noserverino`**: Megelőzi a Btrfs fájlrendszerű Synology köteteken előforduló 64-bites inode számítási hibákat.

### 3.4. PAM sorrend ellenőrzése (`/etc/pam.d/common-session`)
Nyisd meg a `/etc/pam.d/common-session` fájlt, és győződj meg arról, hogy a `pam_sss.so` **megelőzi** a `pam_mount.so` sort (különben a csatolás még azelőtt lefutna, hogy az SSSD letette volna a Kerberos jegyet a `/tmp` könyvtárba):

```text
session [default=1]                     pam_permit.so
session requisite                       pam_deny.so
session required                        pam_permit.so
session optional                        pam_umask.so
session required                        pam_unix.so
session optional                        pam_sss.so
session optional                        pam_systemd.so
session optional                        pam_mkhomedir.so umask=0077
session optional                        pam_mount.so
```

---

## 4. LÉPÉS: Reprodukálható Telepítőszkript a 20 Kubuntu Klienshez

Mentsd el az alábbi szkriptet `setup-ad-kubuntu.sh` néven, és futtasd minden új Kubuntu 26.04 LTS kliensen (`sudo bash setup-ad-kubuntu.sh`).

```bash
#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Kubuntu 26.04 LTS -> Synology DSM 7.4 AD + SMB3.1.1 (pam_mount) telepítő
# ==============================================================================

# --- KONFIGURÁCIÓS VÁLTOZÓK (MÓDOSÍTSD A SAJÁT HÁLÓZATODNAK MEGFELELŐEN) ---
DOMAIN_LOWER="tartomany.local"
DOMAIN_UPPER="TARTOMANY.LOCAL"
NAS_FQDN="nas.tartomany.local"
NAS_IP="192.168.10.10"
AD_ADMIN="Administrator"
# ------------------------------------------------------------------------------

if [[ $EUID -ne 0 ]]; then
   echo "HIBA: Futtasd root jogosultsággal (sudo bash $0)"
   exit 1
fi

echo "[1/7] Időszinkron (NTP) beállítása a Synology NAS-ra ($NAS_IP)..."
mkdir -p /etc/systemd/timesyncd.conf.d
cat << EOF > /etc/systemd/timesyncd.conf.d/ad-ntp.conf
[Time]
NTP=${NAS_IP}
EOF
systemctl restart systemd-timesyncd

echo "[2/7] Szükséges csomagok telepítése..."
apt-get update
DEBIAN_FRONTEND=noninteractive apt-get install -y     realmd sssd sssd-tools libnss-sss libpam-sss adcli     samba-common-bin oddjob oddjob-mkhomedir packagekit     krb5-user libpam-mount cifs-utils keyutils

echo "[3/7] Kerberos (/etc/krb5.conf) konfigurálása..."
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

echo "[4/7] Tartományba léptetés ($DOMAIN_LOWER)..."
if ! realm list | grep -q "${DOMAIN_LOWER}"; then
    realm join --verbose -U "${AD_ADMIN}" "${DOMAIN_LOWER}"
else
    echo "A gép már tagja a tartománynak."
fi

echo "[5/7] SSSD (/etc/sssd/sssd.conf) konfigurálása..."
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
ad_gpo_access_control = permissive
EOF
chmod 600 /etc/sssd/sssd.conf
systemctl restart sssd

echo "[6/7] PAM és mkhomedir engedélyezése..."
pam-auth-update --enable mkhomedir

echo "[7/7] pam_mount (/etc/security/pam_mount.conf.xml) konfigurálása..."
cp -n /etc/security/pam_mount.conf.xml /etc/security/pam_mount.conf.xml.orig || true
cat << EOF > /etc/security/pam_mount.conf.xml
<?xml version="1.0" encoding="utf-8" ?>
<!DOCTYPE pam_mount SYSTEM "pam_mount.conf.xml.dtd">
<pam_mount>
    <debug enable="0" />
    <luserconf name=".pam_mount.conf.xml" />
    <mntoptions allow="nosuid,nodev,loop,encryption,fsck,nonempty,allow_root,allow_other,sec,cruid,uid,gid,vers,iocharset,file_mode,dir_mode,noserverino" />
    <mntoptions require="nosuid,nodev" />
    <logout wait="2000" hup="yes" term="yes" kill="no" />

    <volume fstype="cifs"
            server="${NAS_FQDN}"
            path="kozos"
            mountpoint="/media/%(USER)/kozos"
            uid="10000-2000000000"
            options="sec=krb5,cruid=%(USERUID),uid=%(USERUID),gid=%(USERGID),vers=3.1.1,iocharset=utf8,noserverino" />

    <volume fstype="cifs"
            server="${NAS_FQDN}"
            path="penzugy"
            mountpoint="/media/%(USER)/penzugy"
            uid="10000-2000000000"
            sgrp="penzugy_csoport"
            options="sec=krb5,cruid=%(USERUID),uid=%(USERUID),gid=%(USERGID),vers=3.1.1,iocharset=utf8,noserverino" />
</pam_mount>
EOF

echo "KÉSZ! Indítsd újra a klienst, és jelentkezz be egy tartományi felhasználóval."
```

---

## 5. LÉPÉS: Ellenőrzés és Hibakeresés (Troubleshooting)

Miután újraindítottad a Kubuntu klienst és beléptél egy tartományi felhasználóval (pl. `kovacs.janos`), nyiss egy terminált és futtasd az alábbi ellenőrző parancsokat:

### 5.1. Ellenőrző lista
1. **Tartományi felhasználó és csoportok ellenőrzése:**
   ```bash
   id
   ```
   *Elvárt:* A felhasználó UID-ja `10000` feletti, és látszanak az AD csoportjai (pl. `domain users`, `penzugy_csoport`).

2. **Kerberos jegy (TGT és CIFS) ellenőrzése:**
   ```bash
   klist
   ```
   *Elvárt:* Látnod kell a `krbtgt/TARTOMANY.LOCAL@TARTOMANY.LOCAL` jegyet, valamint a csatolás után a `cifs/nas.tartomany.local@TARTOMANY.LOCAL` jegyet.

3. **Felcsatolt SMB3.1.1 megosztás és titkosítás ellenőrzése:**
   ```bash
   mount | grep cifs
   ```
   *Elvárt:* Látszik a `vers=3.1.1`, `sec=krb5`, és a `seal` (ha a titkosítás aktív).

### 5.2. Gyakori hibák és megoldásuk

| Hiba / Tünet | Ok | Megoldás |
| :--- | :--- | :--- |
| `mount error(126): Required key not available` | A `cifs.upcall` nem találja a Kerberos jegyet, vagy rossz a szervernév. | Ellenőrizd, hogy az `/etc/krb5.conf`-ban `FILE:/tmp/krb5cc_%{uid}` szerepel-e, és a `pam_mount.conf.xml`-ben FQDN (`nas.tartomany.local`) van-e IP-cím helyett. |
| `mount error(13): Permission denied` | A felhasználónak nincs jogosultsága a Synology megosztott mappához, vagy az NTLMv1/SMB1 ütközik. | Ellenőrizd a DSM-ben a *Megosztott mappa > Engedélyek > Tartományi csoportok* beállítást. |
| Belépéskor lefagy vagy lassú a kilépés | Valamelyik program (pl. LibreOffice vagy Dolphin) nyitva tart egy fájlt a megosztáson kilépéskor. | A `<logout wait="2000" hup="yes" term="yes" kill="no" />` beállítás a `pam_mount.conf.xml`-ben bezárja a fájlt fogó folyamatokat. |
| Hibakeresési naplók megtekintése | Részletes hibaok keresése. | Állítsd a `<debug enable="1" />` értéket a `pam_mount.conf.xml`-ben, majd nézd meg a `journalctl -xe | grep -iE "pam_mount|cifs"` kimenetét. |
