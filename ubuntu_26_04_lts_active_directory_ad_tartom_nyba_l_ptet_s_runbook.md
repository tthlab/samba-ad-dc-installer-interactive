# Ubuntu 26.04 LTS Active Directory (AD) tartományba léptetés – Runbook

Ez a runbook Michael Waterman (*Domain Join Ubuntu 26.04 LTS to Active Directory, the Sequel*, 2026. december 23.) cikke alapján készült. Bemutatja az Ubuntu 26.04 LTS munkaállomás Active Directory (Samba AD / Microsoft AD DS) tartományba léptetésének lépéseit, a hitelesítés ellenőrzését, valamint egy tipikus, a Synology Directory Server környezetben előforduló **GPO (`GPT.INI`) tabulátor karakter** okozta bejelentkezési hiba elhárítását.

## 1. Referenciakörnyezet és változók

Az alábbi parancsokban a cikkben használt példaértékek szerepelnek. Saját környezetben cseréld le ezeket a megfelelő adatokra!

| Komponens | Példaérték | Megjegyzés | 
| ----- | ----- | ----- | 
| **Operációs rendszer** | Ubuntu Desktop 26.04.1 LTS | Kliens OS | 
| **Gépnév (Hostname)** | `lnx-vm-wrk-01` | Munkaállomás neve | 
| **AD Tartomány** | `water.lan` | DNS / AD domain | 
| **Kerberos Realm** | `WATER.LAN` | Mindig NAGYBETŰS! | 
| **Domain Controller** | `server.water.lan` | DC FQDN | 
| **Teszt felhasználó** | `michael` | Domain felhasználónév | 
| **AD Adminisztrátor** | `administrator` | Tartományba léptetéshez (lehetőleg dedikált fiókot használj!) | 

## 2. Előkészületek (Ubuntu)

A tartományba léptetés előtt biztosítani kell a rendszer naprakészségét, a helyes gépnevet, a DNS-feloldást és a pontos időszinkronizációt.

### 2.1 Rendszer frissítése

```bash
sudo apt update && sudo apt upgrade -y
```

### 2.2 Gépnév (Hostname) beállítása

```bash
sudo hostnamectl set-hostname lnx-vm-wrk-01
```

### 2.3 DNS-beállítások és SRV rekordok ellenőrzése

A kliensnek olyan DNS-kiszolgálót kell használnia, amely képes feloldani az Active Directory névterét és annak szolgáltatásrekordjait (SRV).

```bash
resolvectl status
resolvectl query server.water.lan
resolvectl query --type=SRV _ldap._tcp.dc._msdcs.water.lan
resolvectl query --type=SRV _kerberos._tcp.water.lan
```

### 2.4 Időszinkronizáció ellenőrzése és beállítása

A Kerberos hitelesítéshez elengedhetetlen a pontos idő (általában max. 5 perc eltérés engedélyezett). Alapértelmezés szerint az Ubuntu a `systemd-timesyncd` segítségével külső vagy DHCP-n kapott NTP-kiszolgálókhoz szinkronizál, **nem** automatikusan a Domain Controllerhez.

Először ellenőrizd az aktuális állapotot:

```bash
timedatectl status
timedatectl show-timesync --all
```

Éles vagy zárt (belső) AD környezetben érdemes a klienst közvetlenül a Domain Controllerhez (`server.water.lan`) szinkronizálni. Válassz az alábbi két opció közül (soha ne futtasd a kettőt egyszerre!):

#### A) Opció: Beépített `systemd-timesyncd` irányítása a DC-re (Egyszerűbb)
Ha nem szeretnél új csomagot telepíteni, add meg a DC-t NTP-forrásként a `systemd-timesyncd` konfigurációjában:

```bash
sudo sed -i 's/^#NTP=.*/NTP=server.water.lan/' /etc/systemd/timesyncd.conf
sudo systemctl restart systemd-timesyncd
timedatectl show-timesync --all
```
*(Megjegyzés: ha a fájlban nincs `#NTP=` sor, a `[Time]` szekció alá manuálisan vedd fel az `NTP=server.water.lan` sort.)*

#### B) Opció: `chrony` használata (Ajánlott szigorúbb / belső környezetben)
A `chrony` pontosabb és gyorsabb időszinkronizációt biztosít, valamint jobban kezeli a hálózati megszakításokat és a több DC-s környezetet. Telepítés előtt kapcsold ki a `systemd-timesyncd`-t az ütközések elkerülése érdekében:

```bash
sudo systemctl disable --now systemd-timesyncd
sudo apt install chrony -y
```

Add hozzá a Domain Controllert forrásként (a `/etc/chrony/chrony.conf` fájl végére vagy a `/etc/chrony/sources.d/` alá):

```bash
echo "server server.water.lan iburst" | sudo tee /etc/chrony/sources.d/ad-dc.sources
sudo systemctl restart chrony
```

Ellenőrzés:

```bash
chronyc sources -v
chronyc tracking
```

## 3. Szükséges csomagok telepítése

Az Ubuntu a `realmd` és az `SSSD` csomagokat használja az AD integrációhoz.

```bash
sudo apt install realmd sssd sssd-tools \
  sssd-ad libnss-sss libpam-sss adcli \
  samba-common-bin -y
```

## 4. Tartományba léptetés (Domain Join)

### 4.1 Tartomány felderítése

Ellenőrizd, hogy az Ubuntu látja-e a tartományt és a Kerberos realm-et:

```bash
realm discover water.lan
```

### 4.2 Csatlakozás a tartományhoz

```bash
sudo realm join --user=administrator water.lan
```

### 4.3 Tagság és SSSD konfiguráció ellenőrzése

```bash
realm list
sudo cat /etc/sssd/sssd.conf
```

*Példa a generált `/etc/sssd/sssd.conf` fájlra:*

```ini
[sssd]
domains = water.lan
config_file_version = 2
services = nss, pam

[domain/water.lan]
default_shell = /bin/bash
krb5_store_password_if_offline = True
cache_credentials = True
krb5_realm = WATER.LAN
realmd_tags = manages-system joined-with-adcli
id_provider = ad
fallback_homedir = /home/%u@%d
ad_domain = water.lan
use_fully_qualified_names = True
ldap_id_mapping = True
access_provider = ad
```

## 5. A tartományba léptetés ellenőrzése

A sikeres `realm join` önmagában nem garantálja, hogy a felhasználók be is tudnak jelentkezni. Telepítsd a teszteléshez és hibakereséshez szükséges segédprogramokat:

```bash
sudo apt install krb5-user smbclient -y
```

1. **Gépfiók és hitelesítő adatok ellenőrzése:**

   ```bash
   sudo adcli testjoin --domain=water.lan
   ```

   *(Elvárt kimenet: `Successfully validated join to domain water.lan`)*

2. **Felhasználó és csoporttagságok feloldása:**

   ```bash
   id michael@water.lan
   getent passwd michael@water.lan
   ```

3. **Kerberos hitelesítés tesztelése (TGT kérése és törlése):**

   ```bash
   kinit michael@WATER.LAN
   klist
   kdestroy
   ```

## 6. Bejelentkezés és Home könyvtár beállítása

Engedélyezd a home könyvtár automatikus létrehozását a domain felhasználók számára első bejelentkezéskor:

```bash
sudo pam-auth-update --enable mkhomedir
```

Ezután jelentkezz ki, válaszd a **"Not listed?"** (Nincs a listában?) opciót a bejelentkezési képernyőn, és add meg a domain hitelesítő adatokat (pl. `michael@water.lan`).

## 7. Hibaelhárítás: Bejelentkezési hiba (`GPT.INI` tabulátor karakter)

### 7.1 A jelenség

A gép sikeresen csatlakozott a tartományhoz, működik a névfeloldás és a Kerberos (`kinit`), de az interaktív bejelentkezés meghiúsul:

> *"Sorry, password authentication didn't work, please try again."*

### 7.2 Diagnosztika (Autentikáció vs. Autorizáció)

Jelentkezz be helyi felhasználóval, majd teszteld a PAM account autorizációt:

```bash
sudo sssctl user-checks -a acct -s gdm-password michael@water.lan
```

Ha a kimenet `pam_acct_mgmt: System error`, növeld meg átmenetileg az SSSD naplózási szintjét:

```bash
sudo sssctl debug-level 6
```

Ismételd meg a tesztet, majd vizsgáld meg az alábbi naplófájlokat:

* `/var/log/sssd/sssd_pam.log`
* `/var/log/sssd/sssd_water.lan.log`
* `/var/log/sssd/gpo_child.log`

**Tipikus hibaüzenet a `gpo_child.log` fájlban:**

```text
Error (9) on line 2: Invalid space character at the beginning of the line.
```

A lokálisan gyorsítótárazott `GPT.INI` fájl ellenőrzése (a `-A` kapcsoló láthatóvá teszi a rejtett karaktereket, a `^I` a vízszintes tabulátort jelöli):

```bash
sudo cat -A '/var/lib/sss/gpo_cache/water.lan/Policies/{31B2F340-016D-11D2-945F-00C04FB984F9}/GPT.INI'
```

*(A Microsoft `[MS-GPOL]` specifikációja szerint a kulcs azonosítója előtt nem állhat whitespace/tabulátor karakter, ezért az SSSD elutasítja a fájlt.)*

### 7.3 Megoldás (GPO-alapú hozzáférés-vezérlés kikapcsolása nélkül)

> **Figyelem:** A `SYSVOL` közvetlen módosítása előtt mindig készíts biztonsági mentést, és tartsd be a változáskezelési szabályokat!

1. **Eredeti `GPT.INI` letöltése a `SYSVOL` megosztásról:**

   ```bash
   smbclient //server.water.lan/SYSVOL -U 'WATER\administrator'
   ```

   Az `smbclient` promptban:

   ```text
   cd water.lan
   cd Policies
   cd {31B2F340-016D-11D2-945F-00C04FB984F9}
   get GPT.INI /tmp/GPT-original.INI
   exit
   ```

2. **A hibás tabulátor karakter eltávolítása és ellenőrzése:**

   ```bash
   sed 's/^[[:blank:]]*Version[[:blank:]]*=[[:blank:]]*/Version=/' \
     /tmp/GPT-original.INI > /tmp/GPT-fixed.INI
   
   diff -u /tmp/GPT-original.INI /tmp/GPT-fixed.INI
   ```

3. **Javított fájl visszatöltése a `SYSVOL`-ra:**

   ```bash
   smbclient //server.water.lan/SYSVOL -U 'WATER\administrator'
   ```

   Az `smbclient` promptban:

   ```text
   cd water.lan
   cd Policies
   cd {31B2F340-016D-11D2-945F-00C04FB984F9}
   put /tmp/GPT-fixed.INI GPT.INI
   exit
   ```

4. **SSSD GPO cache törlése és szolgáltatás újraindítása:**

   ```bash
   sudo systemctl stop sssd
   sudo rm -rf '/var/lib/sss/gpo_cache/water.lan/Policies/{31B2F340-016D-11D2-945F-00C04FB984F9}'
   sudo systemctl start sssd
   ```

### 7.4 Javítás ellenőrzése és debug szint visszaállítása

```bash
sudo sssctl user-checks -a acct -s gdm-password michael@water.lan
```

*(Elvárt kimenet: `pam_acct_mgmt: Success`)*

Végül állítsd vissza a normál naplózási szintet:

```bash
sudo sssctl debug-level 2
```

## 8. Opcionális beállítás: Rövid felhasználónév használata

Egyetlen tartomány esetén kényelmesebb lehet, ha a felhasználóknak nem kell beírniuk a `@water.lan` utótagot (és a home könyvtár is `/home/felhasznalo` lesz).

> **Megjegyzés:** Többtartományos (multi-domain) környezetben ajánlott az FQDN (`use_fully_qualified_names = True`) megtartása a névütközések elkerülése érdekében. A `fallback_homedir` módosítása nem migrálja automatikusan a meglévő home könyvtárakat.

```bash
# Rövid felhasználónév engedélyezése
sudo sed -i 's/^use_fully_qualified_names = True/use_fully_qualified_names = False/' /etc/sssd/sssd.conf

# Home könyvtár útvonal egyszerűsítése (opcionális)
sudo sed -i 's|^fallback_homedir = .*|fallback_homedir = /home/%u|' /etc/sssd/sssd.conf

# Konfiguráció ellenőrzése és újraindítás
sudo sssctl config-check
sudo systemctl restart sssd

# Ellenőrzés
id michael
getent passwd michael
```

## 9. Gyorsreferencia (Hibaelhárítási parancsok)

| Parancs | Cél | 
| ----- | ----- | 
| `timedatectl show-timesync --all` | `systemd-timesyncd` állapot és NTP-szerver ellenőrzése |
| `chronyc sources -v` | `chrony` időforrások és szinkronizáció ellenőrzése |
| `realm discover water.lan` | Tartomány felderítésének ellenőrzése | 
| `realm list` | Tartománytagság ellenőrzése | 
| `sudo adcli testjoin --domain=water.lan` | Gépfiók hitelesítő adatainak ellenőrzése | 
| `id michael@water.lan` | Identitás és csoporttagság feloldása | 
| `kinit michael@WATER.LAN` | Kerberos hitelesítés tesztelése | 
| `klist` | Aktív Kerberos ticketek listázása | 
| `sudo sssctl config-check` | SSSD konfiguráció szintaktikai ellenőrzése | 
| `sudo sssctl user-checks -a acct -s gdm-password michael@water.lan` | PAM account autorizáció tesztelése | 
| `sudo sssctl debug-level 6` | Részletes naplózás ideiglenes bekapcsolása | 
| `sudo systemctl restart sssd` | SSSD újraindítása (visszaállítja a konfigban lévő debug szintet) | 