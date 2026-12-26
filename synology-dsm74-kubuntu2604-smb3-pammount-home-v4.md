# Synology DSM 7.4 (AD) + Kubuntu 26.04 LTS: Reprodukálható SMB3, Kerberos és `pam_mount` (Home + Kvóta + Megosztások) telepítési útmutató

Ez a dokumentum egy teljes, reprodukálható technikai útmutató, amely bemutatja, hogyan kell **Synology DSM 7.4** (önálló Active Directory tartományvezérlőként működő *Synology Directory Server*) és **Kubuntu 26.04 LTS** kliensek között jelszó nélküli, Kerberos-hitelesített (`sec=krb5`) **SMB3.1.1** fájlmegosztást, **hálózati saját mappát (Home)** és **felhasználói tárhelykvótákat (User Quota)** beállítani `pam_mount` segítségével.

---

## 0. Környezeti alapadatok (Helyettesítsd a sajátoddal!)

A dokumentumban szereplő példák az alábbi referencia-adatokra épülnek:

*   **Tartomány (Realm):** `TARTOMANY.LOCAL` (kisbetűs DNS név: `tartomany.local`)
*   **Synology NAS FQDN:** `nas.tartomany.local`
*   **Synology NAS IP-címe:** `192.168.10.10`
*   **Kötet fájlrendszere a NAS-on:** `Btrfs` (a felhasználói/megosztott mappák kvótázásához Btrfs kötet szükséges)
*   **Megosztott mappák a NAS-on:**
    *   `homes` (Synology beépített felhasználói saját mappa)
    *   `kozos` (minden tartományi felhasználó számára elérhető közös mappa)
    *   `penzugy` (csak a `penzugy_csoport` tagjainak elérhető mappa)
*   **Kliens operációs rendszer:** Kubuntu 26.04 LTS (KDE Plasma)

---

## 1. LÉPÉS: Synology DSM 7.4 előkészítése

### 1.1. DNS és hálózati beállítások ellenőrzése
1. Nyisd meg a DSM webes felületét: **Vezérlőpult > Hálózat > Általános**.
2. Győződj meg róla, hogy az **Elsődleges DNS-kiszolgáló** a NAS saját statikus IP-címe (`192.168.10.10`) vagy a `127.0.0.1`.
3. A **Hálózati csatoló** fülön ellenőrizd, hogy a NAS statikus IP-címmel rendelkezik.

### 1.2. Synology Directory Server ellenőrzése és Felhasználói főkönyvtár (User Home) engedélyezése
1. Nyisd meg a **Synology Directory Server** csomagot, és a **Beállítások** menüpontban engedélyezd a **Teljesítménymódot (Performance mode)** a gyorsabb beléptetéshez.
2. Lépj a **Vezérlőpult > Felhasználó és csoport > Speciális** fülre.
3. Görgess le a **Felhasználói főkönyvtár** szekcióhoz, és pipáld be a **Felhasználói főkönyvtár szolgáltatás engedélyezése** opciót.
4. Kattints a **Tartományi felhasználók** fülre, majd a **Felhasználói főkönyvtár** gombra, és itt is engedélyezd a szolgáltatást.
   * *Eredmény:* A NAS létrehozza a `homes` megosztást, amelyen belül minden belépő felhasználónak automatikusan létrejön a saját alkönyvtára (a Kerberos-hitelesített `home` dinamikus megosztáson keresztül azonban mindenki közvetlenül a saját mappáját látja `//nas.tartomany.local/home` néven!).

### 1.3. Saját tárhely (Felhasználói főkönyvtár) kvóták részletes beállítása
A Synology DSM 7.4 **Btrfs** fájlrendszeren támogatja a pontos, felhasználónkénti és csoportszintű tárhelykvótákat a `homes` megosztott mappán belül. Ha beállítod, a Kubuntu kliensen a Dolphin fájlkezelő és a `df -h` parancs is **nem a teljes NAS-kötet szabad helyét, hanem a felhasználó saját kvótájából fennmaradó szabad tárhelyet** fogja mutatni!

#### A) Kötet- és megosztott mappa szintű kvóta engedélyezése
1. Nyisd meg a **Tároláskezelőt (Storage Manager)**, és ellenőrizd a **Tárolás** menüpontban, hogy a kötet, amelyen a `homes` mappa található, **Btrfs** fájlrendszerű.
2. Lépj a **Vezérlőpult > Megosztott mappa** menüpontba.
3. Válaszd ki a **`homes`** megosztott mappát, majd kattints a **Szerkesztés** gombra.
4. Válts a **Speciális** fülre:
   * Pipáld be a **Megosztott mappa kvótájának engedélyezése** opciót *(opcionális, ha a teljes `homes` mappának is akarsz egy felső korlátot szabni, pl. 2 TB)*.
   * Pipáld be a **Felhasználói kvóta engedélyezése** opciót *(ez teszi lehetővé, hogy minden tartományi felhasználó saját korlátot kapjon a `homes` mappán belül)*.
5. Kattints a **Mentés** gombra.

#### B) Alapértelmezett kvóta beállítása minden tartományi felhasználónak (vagy csoportnak)
1. Lépj a **Vezérlőpult > Tartomány/LDAP** menüpontba, és válaszd a **Tartományi felhasználók** (vagy a **Vezérlőpult > Felhasználó és csoport > Tartományi felhasználók**) fület.
2. Jelölj ki egy felhasználót (vagy tömeges szerkesztéshez jelölj ki több felhasználót a `Shift`/`Ctrl` billentyűvel), és kattints a **Szerkesztés** gombra.
3. Válts a **Kvóta** fülre:
   * Keresd meg a **`homes`** megosztott mappa sorát.
   * Add meg a felhasználó maximális saját tárhelyét (pl. `50` GB vagy `100` GB – a mértékegységet a legördülő listából választhatod ki: MB, GB, TB).
   * Kattints a **Mentés** gombra.

#### C) Csoportszintű kvóta szabályok (Ajánlott 20+ felhasználónál és új belépőknél)
Hogy ne kelljen minden új tartományi felhasználónál kézzel beállítani a kvótát:
1. Lépj a **Vezérlőpult > Tartomány/LDAP > Tartományi csoportok** (vagy **Felhasználó és csoport > Tartományi csoportok**) fülre.
2. Válaszd ki a **`Domain Users`** csoportot (vagy egy saját csoportot, pl. `Irodai_Dolgozok`), majd kattints a **Szerkesztés > Kvóta** fülre.
3. A **`homes`** megosztásnál add meg az alapértelmezett felhasználónkénti korlátot (pl. `50 GB`).
   * *Fontos szabály:* A Synology DSM-ben a **felhasználói szintű kvóta felülírja a csoportszintű kvótát**. Ha egy vezetőnek vagy grafikusnak több helyre van szüksége (pl. `200 GB`), elég csak az ő saját felhasználói fiókjánál átírni a kvótát, míg mindenki más automatikusan megkapja a `Domain Users` csoportra beállított `50 GB`-ot.
   * Ha egy felhasználó több olyan csoportnak is tagja, amelyhez kvóta van rendelve, a **nagyobb kvótaérték** érvényesül.

#### D) Kvóta-riasztások és figyelés beállítása
1. Nyisd meg: **Vezérlőpult > Értesítés > Szabályok**.
2. A **Tárolás** kategóriában ellenőrizd, hogy a **Felhasználói kvóta megtelt** / **Megosztott mappa kvótája megtelt** értesítések aktívak-e, így rendszergazdaként azonnal jelzést kapsz, ha valaki eléri a korlátját.
3. A tényleges foglaltságot bármikor ellenőrizheted a **Tároláskezelő > Használati előzmények** vagy a **Vezérlőpult > Megosztott mappa > `homes` > Szerkesztés > Kvóta** nézetben.

### 1.4. NTP szolgáltatás engedélyezése a Synology NAS-on
Ahhoz, hogy a kliensek `chrony` szolgáltatása közvetlenül a tartományvezérlőhöz tudja szinkronizálni az órát:
1. Nyisd meg: **Vezérlőpult > Területi beállítások > Idő**.
2. A **Kiszolgáló** résznél válassz egy megbízható külső NTP szervert (pl. `pool.ntp.org`), és kattints a **Frissítés most** gombra.
3. Lépj át az **NTP szolgáltatás** fülre, és pipáld be az **NTP szolgáltatás engedélyezése** opciót, majd kattints az **Alkalmaz** gombra.

### 1.5. SMB3 és titkosítás konfigurálása
1. Nyisd meg: **Vezérlőpult > Fájlszolgáltatások > SMB**.
2. Pipáld be az **SMB szolgáltatás engedélyezése** opciót.
3. Kattints a **Speciális beállítások** gombra:
   * **Maximális SMB protokoll:** `SMB3`
   * **Minimális SMB protokoll:** `SMB2`
   * **Titkosított átvitel (SMB Encryption):** `Automatikus` (vagy `Engedélyezve`)
   * **Opportunistic Locking engedélyezése:** Bekapcsolva
   * **SMB2/SMB3 tartós leírók (Durable Handles) engedélyezése:** Bekapcsolva *(Különösen fontos hálózati Home mappáknál, hogy egy rövid hálózati ingadozás ne akassza meg a nyitott fájlokat!)*
   * **NTLMv1 hitelesítés engedélyezése:** Kikapcsolva
4. Mentsd el a beállításokat (**Alkalmaz**).

### 1.6. Megosztott mappák jogosultságainak beállítása
1. Lépj a **Vezérlőpult > Megosztott mappa** menüpontba.
2. Válaszd ki a megosztást (pl. `kozos`), majd kattints a **Szerkesztés > Engedélyek** fülre.
3. A bal felső legördülő menüben válts át a **Tartományi felhasználók** vagy **Tartományi csoportok** nézetre.
4. Add meg a megfelelő **Olvasás/Írás** jogosultságokat a releváns AD csoportoknak (pl. `Domain Users` a `kozos` mappához, `penzugy_csoport` a `penzugy` mappához).

---

## 2. LÉPÉS: Kubuntu 26.04 LTS kliens előkészítése és tartományba léptetése

> **Architekturális döntés a Home mappához (KDE Plasma stabilitás):**
> A KDE Plasma (Kubuntu) rendkívül sok apró zárolási fájlt (`.lock`), SQLite adatbázist (Baloo, Akonadi) és UNIX socketet hoz létre a `/home/<user>` gyökerében. Ha a teljes `/home/<user>` könyvtárat SMB-n keresztül csatolod, ezek a zárolások lassulást vagy belépési hibát okozhatnak.
> **Ajánlott megoldás:** A `/home/<user>` maradjon a gyors helyi SSD-n a rendszer- és KDE-konfigurációk számára, míg a felhasználó **munkamappái (`Dokumentumok`, `Letöltések`, `Asztal`, `Képek` vagy egy központi `Sajat_Tarhely`)** közvetlenül a NAS-on lévő saját Home megosztására csatolódnak fel.

### 2.1. Szükséges csomagok telepítése (beleértve a `chrony`-t)
Futtasd az alábbi parancsokat a Kubuntu kliensen (a `chrony` telepítése automatikusan lecseréli az alapértelmezett `systemd-timesyncd` szolgáltatást):

```bash
sudo apt update
sudo apt install -y chrony realmd sssd sssd-tools libnss-sss libpam-sss adcli     samba-common-bin oddjob oddjob-mkhomedir packagekit     krb5-user libpam-mount cifs-utils keyutils
```
*(Ha a `krb5-user` telepítésekor rákérdez az alapértelmezett Kerberos realm-re, írd be nagybetűvel: `TARTOMANY.LOCAL`.)*

### 2.2. Időszinkronizáció konfigurálása `chrony` segítségével
A Kerberos hitelesítés 5 percnél nagyobb óraeltérés esetén elutasítja a belépést. A `chrony` gyorsabb és pontosabb szinkronizációt biztosít, mint a `systemd-timesyncd`, és bootoláskor a `makestep` opcióval azonnal helyreteszi a nagyobb óraeltéréseket is.

Állítsd be a Synology NAS-t elsődleges időforrásként a `/etc/chrony/conf.d/synology-ad.conf` fájlban:

```bash
sudo tee /etc/chrony/conf.d/synology-ad.conf > /dev/null << 'EOF'
# Synology AD tartományvezérlő mint elsődleges NTP forrás
server 192.168.10.10 iburst prefer

# Ha az óraeltérés nagyobb mint 1 másodperc, az első 3 frissítéskor ugrással javítja
makestep 1.0 3
EOF

sudo systemctl enable --now chrony
sudo systemctl restart chrony
chronyc sources -v
chronyc tracking
```
*(A `chronyc sources -v` kimenetében a `192.168.10.10` előtt egy `^*` jelzésnek kell megjelennie, ami igazolja az aktív szinkronizációt.)*

### 2.3. DNS feloldás ellenőrzése
Győződj meg róla, hogy a kliens a Synology NAS-t használja DNS szerverként:

```bash
resolvectl status
host -t SRV _ldap._tcp.tartomany.local
host nas.tartomany.local
```
*(Mindkét `host` parancsnak a NAS IP-címét kell visszaadnia.)*

### 2.4. Tartományba léptetés (`realm join`)
Léptesd be a Kubuntu gépet a Synology tartományba a tartományi rendszergazda fiókkal:

```bash
sudo realm discover tartomany.local
sudo realm join --user=Administrator tartomany.local
```

### 2.5. Helyi profilkönyvtár automatikus létrehozásának engedélyezése
Engedélyezd a `pam_mkhomedir` modult, hogy az első belépéskor a helyi `/home/<user>` váza létrejöjjön (ide kerülnek a KDE gyorsítótárak és ide csatolódik fel a hálózati Home):

```bash
sudo pam-auth-update --enable mkhomedir
```

### 2.6. SSSD finomhangolása (`/etc/sssd/sssd.conf`)
Állítsd be az SSSD konfigurációt úgy, hogy a felhasználók rövid névvel (`sAMAccountName`) tudjanak belépni, a belépőképernyőn megjelenjen a teljes nevük (`displayName`), a hitelesítő adatok gyorsítótárazva legyenek, és a kliens automatikusan frissítse a saját DNS-rekordját valamint gépfiók-jelszavát:

```bash
AD_DOMAIN="tartomany.local"
AD_REALM="TARTOMANY.LOCAL"
MEMCACHE_TIMEOUT=300
ENTRY_CACHE_TIMEOUT=5400

sudo tee /etc/sssd/sssd.conf > /dev/null << EOF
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

sudo chmod 600 /etc/sssd/sssd.conf
sudo systemctl restart sssd
```

#### Miért fontosak ezek a finomhangolások Synology AD mellett?
*   **`ad_gpo_access_control = permissive`:** Megakadályozza, hogy a Synology Samba alapú `SysVol` GPO-lekérdezése jogosultsági hiba miatt kizárja a Kubuntu felhasználókat belépéskor.
*   **`ldap_user_gecos = displayName`:** Az SDDM belépőképernyőn a felhasználók teljes nevét jeleníti meg a technikai felhasználónév helyett.
*   **`ldap_referrals = False`:** Kikapcsolja a felesleges LDAP-átirányítási köröket, ami gyorsítja a csoport- és felhasználó-lekérdezéseket.
*   **`sudo_provider = ad` (Megjegyzés):** Ha az AD sémában nincs felvéve `sudoRole` objektum, és a helyi rendszergazdai jogokat `/etc/sudoers.d/` alatt AD csoporttal kezeled, a `sudo_provider = none` (és a `services` sorból a `sudo` kivétele) elkerüli a felesleges LDAP-lekérdezéseket `sudo` futtatásakor.
*   **`dyndns_update = True`:** Ha a kliensen Docker vagy VPN interfész is fut, érdemes a `[domain/...]` blokkot kiegészíteni a fizikai hálózati kártya nevével (pl. `dyndns_iface = enp3s0`), hogy ne regisztráljon belső virtuális IP-címet a Synology DNS-be.

---

## 3. LÉPÉS: Kerberos és `pam_mount` konfigurálása (Home + Megosztások)

### 3.1. Kerberos jegytároló beállítása (`/etc/krb5.conf`)
A `cifs.upcall` modul számára a fájl alapú Kerberos jegytároló (`FILE:/tmp/krb5cc_%{uid}`) a legstabilabb megoldás belépéskori azonnali csatoláshoz:

```bash
sudo tee /etc/krb5.conf > /dev/null << 'EOF'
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

sudo systemctl restart sssd
```

### 3.2. A `pam_mount.conf.xml` konfigurálása (Saját Home mappa + Közös megosztások)
A Synology NAS a bejelentkezett felhasználó saját Home könyvtárát a dinamikus **`home`** megosztási néven (`//nas.tartomany.local/home`) szolgálja ki (amely automatikusan a `homes/<felhasznalo>` mappára mutat, és érvényesíti a rá beállított felhasználói kvótát).

Készíts biztonsági mentést az eredeti konfigurációról, majd hozd létre a tiszta konfigurációt:

```bash
sudo cp /etc/security/pam_mount.conf.xml /etc/security/pam_mount.conf.xml.bak

sudo tee /etc/security/pam_mount.conf.xml > /dev/null << 'EOF'
<?xml version="1.0" encoding="utf-8" ?>
<!DOCTYPE pam_mount SYSTEM "pam_mount.conf.xml.dtd">
<pam_mount>

    <!-- Hibakereséshez ideiglenesen 1-re állítható, élesben 0 -->
    <debug enable="0" />

    <!-- Helyi rendszerfiókok (UID < 10000) kizárása, hogy a lokális adminra ne fusson le -->
    <luserconf name=".pam_mount.conf.xml" />
    <mntoptions allow="nosuid,nodev,loop,encryption,fsck,nonempty,allow_root,allow_other,sec,cruid,uid,gid,vers,iocharset,file_mode,dir_mode,noserverino,mfsymlinks" />
    <mntoptions require="nosuid,nodev" />

    <!-- 1. FELHASZNÁLÓ SAJÁT HOME MAPPÁJA (Synology 'home' dinamikus megosztás) -->
    <!-- A /home/%(USER)/Sajat_Tarhely alá csatolódik, így a KDE Plasma stabil marad, -->
    <!-- és a Dolphin fájlkezelőben azonnal elérhető a felhasználó saját NAS tárhelye (kvótával együtt). -->
    <volume fstype="cifs"
            server="nas.tartomany.local"
            path="home"
            mountpoint="/home/%(USER)/Sajat_Tarhely"
            uid="10000-2000000000"
            options="sec=krb5,cruid=%(USERUID),uid=%(USERUID),gid=%(USERGID),vers=3.1.1,iocharset=utf8,file_mode=0700,dir_mode=0700,noserverino,mfsymlinks" />

    <!-- 2. KÖZÖS CÉGES MEGOSZTÁS (Minden tartományi felhasználónak) -->
    <volume fstype="cifs"
            server="nas.tartomany.local"
            path="kozos"
            mountpoint="/media/%(USER)/kozos"
            uid="10000-2000000000"
            options="sec=krb5,cruid=%(USERUID),uid=%(USERUID),gid=%(USERGID),vers=3.1.1,iocharset=utf8,file_mode=0770,dir_mode=0770,noserverino,mfsymlinks" />

    <!-- 3. CSOPORT-SPECIFIKUS MEGOSZTÁS (Csak a 'penzugy_csoport' tagjainak) -->
    <volume fstype="cifs"
            server="nas.tartomany.local"
            path="penzugy"
            mountpoint="/media/%(USER)/penzugy"
            uid="10000-2000000000"
            sgrp="penzugy_csoport"
            options="sec=krb5,cruid=%(USERUID),uid=%(USERUID),gid=%(USERGID),vers=3.1.1,iocharset=utf8,file_mode=0770,dir_mode=0770,noserverino,mfsymlinks" />

    <!-- Csatolási és lecsatolási parancsok definíciója -->
    <cifsmount>mount -t cifs //%(SERVER)/%(VOLUME) %(MNTPT) -o %(OPTIONS)</cifsmount>
    <umount>umount %(MNTPT)</umount>

    <mkmountpoint enable="1" remove="true" />

</pam_mount>
EOF
```

#### Fontos paraméterek magyarázata:
*   **`uid="10000-2000000000"`**: Biztosítja, hogy a `pam_mount` **kizárólag az Active Directory felhasználóknál** fusson le (az SSSD alapértelmezetten 10000 feletti UID-okat oszt ki az AD fiókoknak), és ne próbáljon hálózati meghajtót csatolni a helyi `root` vagy lokális rendszergazda fiók belépésekor.
*   **`mfsymlinks`**: Minshall+French szimbolikus linkek támogatása SMB3 felett. Enélkül sok Linux alkalmazás hibát dob, ha szimbolikus linket próbál létrehozni a hálózati saját mappában.
*   **`file_mode=0700,dir_mode=0700` (a Home mappánál)**: A kliens oldalon is szigorúan csak a tulajdonos számára teszi olvashatóvá/írhatóvá a csatolt saját könyvtárat.

### 3.3. Opcionális: XDG alapértelmezett mappák (Dokumentumok, Asztal, Letöltések) átirányítása a NAS Home-ba
Ha azt szeretnéd, hogy a felhasználók által mentett fájlok (pl. LibreOffice dokumentumok, böngésző letöltések) automatikusan a NAS-ra (a kvótázott saját tárhelyre) kerüljenek anélkül, hogy a KDE rendszerfájljai terhelnék a hálózatot, hozz létre egy globális belépési szkriptet az `/etc/profile.d/nas-xdg-dirs.sh` fájlban:

```bash
sudo tee /etc/profile.d/nas-xdg-dirs.sh > /dev/null << 'EOF'
# Csak tartományi felhasználóknál (UID >= 10000) fut le
if [ "$(id -u)" -ge 10000 ] && [ -d "$HOME/Sajat_Tarhely" ]; then
    for dir in Dokumentumok Letöltések Képek Videók Zenék; do
        mkdir -p "$HOME/Sajat_Tarhely/$dir"
        if [ -d "$HOME/$dir" ] && [ ! -L "$HOME/$dir" ]; then
            rmdir "$HOME/$dir" 2>/dev/null
        fi
        if [ ! -e "$HOME/$dir" ]; then
            ln -s "$HOME/Sajat_Tarhely/$dir" "$HOME/$dir"
        fi
    done
fi
EOF

sudo chmod +x /etc/profile.d/nas-xdg-dirs.sh
```
*(Megjegyzés: Ha a kliensek angol nyelvű Kubuntut használnak, a mappaneveket írd át `Documents Downloads Pictures Videos Music` nevekre.)*

### 3.4. PAM modulok sorrendjének ellenőrzése
Ellenőrizd a `/etc/pam.d/common-session` fájlt. A `pam_sss.so` sornak **meg kell előznie** a `pam_mount.so` sort, hogy a csatolás pillanatában a Kerberos jegy már rendelkezésre álljon:

```bash
grep -E "pam_sss|pam_mount|pam_mkhomedir" /etc/pam.d/common-session
```
Elvárt kimenet (a sorrend a lényeg):
```text
session optional                        pam_mkhomedir.so
session optional                        pam_sss.so
session optional                        pam_mount.so
```
*(Ha a `pam_mount.so` előrébb van, nyisd meg a `/etc/pam.d/common-session` fájlt, és helyezd a `pam_sss.so` alá.)*

---

## 4. LÉPÉS: Ellenőrzés, kvóta-teszt és hibakeresés (Troubleshooting)

1. Indítsd újra a Kubuntu klienst (`sudo reboot`), majd a grafikus belépőképernyőn (SDDM) lépj be egy tartományi felhasználóval.
2. Ellenőrizd a `chrony` időszinkront:
   ```bash
   chronyc tracking
   ```
3. Ellenőrizd a Kerberos jegyet:
   ```bash
   klist
   ```
   *Elvárt eredmény:* Látnod kell a `krbtgt/TARTOMANY.LOCAL@TARTOMANY.LOCAL` jegyet, valamint a csatolás után létrejött `cifs/nas.tartomany.local@TARTOMANY.LOCAL` szolgáltatásjegyet.
4. Ellenőrizd az aktív SMB3 csatolásokat és a saját tárhely kvótáját:
   ```bash
   mount | grep cifs
   df -h ~/Sajat_Tarhely
   ```
   *Elvárt eredmény:* A `df -h ~/Sajat_Tarhely` kimenetében a **Méret (Size)** oszlopban a NAS-on beállított felhasználói kvótának (pl. `50G`) kell megjelennie, nem pedig a teljes NAS-kötet méretének. A **Dolphin** fájlkezelő jobb alsó sarkában lévő szabadhely-jelző sáv is pontosan ezt a kvótát mutatja.

### Ha valamelyik megosztás nem csatolódik fel vagy a kvóta nem látszik:
1. Állítsd át a `/etc/security/pam_mount.conf.xml` fájlban a `<debug enable="1" />` értéket.
2. Jelentkezz ki, majd lépj be újra, és nézd meg a rendszernaplót:
   ```bash
   journalctl -b | grep -iE "pam_mount|cifs|krb5"
   ```
3. Gyakori hibaokok:
   * **`Required key not available` (-126):** A kliens nem találja a Kerberos jegyet. Ellenőrizd a `/etc/krb5.conf` fájlban a `default_ccache_name = FILE:/tmp/krb5cc_%{uid}` sort, és hogy telepítve van-e a `keyutils` csomag.
   * **`Permission denied` (-13):** A Synology DSM felületén a megosztott mappánál nincs jogosultsága a tartományi felhasználónak, vagy a *Felhasználói főkönyvtár* nincs engedélyezve a *Tartományi felhasználók* fülön is.
   * **A kvóta helyett a teljes kötet mérete látszik:** A `homes` megosztás **Btrfs** helyett `ext4` köteten van, vagy a *Vezérlőpult > Megosztott mappa > `homes` > Szerkesztés > Speciális* fülön nincs bepipálva a *Felhasználói kvóta engedélyezése* opció.
   * **`Disk quota exceeded` (EDQUOT) hiba mentéskor:** A felhasználó elérte a beállított saját tárhelykorlátját (a Lomtár tartalma is beleszámít, ha a `homes` megosztásnál engedélyezve van a Lomtár!).
