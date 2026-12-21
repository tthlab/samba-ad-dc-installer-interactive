# Arch / Manjaro csatlakoztatása Samba AD DC-hez (SSSD + realmd)

Ez a dokumentáció lépésről lépésre bemutatja, hogyan csatlakoztatható egy **Arch Linux** vagy **Manjaro** (illetve más Arch-alapú, pl. EndeavourOS, Garuda) munkaállomás vagy szerver egy **Samba Active Directory Domain Controller (AD DC)** tartományhoz **SSSD + `realmd` / `adcli`** használatával.

> **Mikor válaszd ezt a megoldást?**
> Ez az ajánlott megközelítés központi hitelesítéshez (asztali környezet, TTY, SSH, `sudo`). Ha a gépen helyi SMB/CIFS fájlmegosztásokat is üzemeltetsz összetett Windows ACL-ekkel, a **Samba + Winbind** megoldás használata javasolt helyette.

---

## Tartalomjegyzék

1. [Környezeti változók és példaadatok](#1-környezeti-változók-és-példaadatok)
2. [Előfeltételek](#2-előfeltételek)
3. [Csomagok telepítése](#3-csomagok-telepítése)
4. [DNS és időszinkronizáció ellenőrzése](#4-dns-és-időszinkronizáció-ellenőrzése)
5. [Csatlakozás a tartományhoz (`realm join`)](#5-csatlakozás-a-tartományhoz-realm-join)
6. [SSSD konfigurálása (`/etc/sssd/sssd.conf`)](#6-sssd-konfigurálása-etcsssdsssdconf)
7. [NSS és PAM beállítása](#7-nss-és-pam-beállítása)
8. [Belépési korlátozások, SSH és `sudo` jogosultságok](#8-belépési-korlátozások-ssh-és-sudo-jogosultságok)
9. [Ellenőrzés és tesztelés](#9-ellenőrzés-és-tesztelés)
10. [Hibakeresés (Troubleshooting)](#10-hibakeresés-troubleshooting)

---

## 1. Környezeti változók és példaadatok

A leírásban az alábbi példaértékek szerepelnek (helyettesítsd a saját hálózatod adataival):

| Paraméter | Példaérték |
| :--- | :--- |
| **DNS tartomány (Domain)** | `samdom.local` |
| **Kerberos Realm** | `SAMDOM.LOCAL` |
| **Samba AD DC IP-címe** | `192.168.1.10` |
| **Tartományi rendszergazda** | `Administrator` |
| **Kliens gépnév (FQDN)** | `workstation01.samdom.local` |

---

## 2. Előfeltételek

1. **Rendszerfrissítés:** Arch és Manjaro alatt kerüld a részleges frissítéseket (`pacman -Sy <csomag>`). Mindig teljes frissítést (`-Syu`) futtass csomagtelepítés előtt.
2. **Hálózati kapcsolat és tűzfal:** A kliensnek el kell érnie a Samba AD DC alábbi portjait:
   - `53` (DNS - TCP/UDP)
   - `88` (Kerberos - TCP/UDP)
   - `123` (NTP - UDP)
   - `389` (LDAP - TCP/UDP) / `636` (LDAPS - TCP)
   - `445` (SMB/CIFS - TCP)
   - `464` (Kerberos jelszócsere - TCP/UDP)
   - `3268` / `3269` (Global Catalog - TCP)
3. **DNS beállítás:** A kliens elsődleges DNS-szervere kötelezően a Samba AD DC legyen, hogy az `_ldap._tcp` és `_kerberos._tcp` SRV rekordok feloldódjanak.
4. **Időszinkronizáció:** A Kerberos hitelesítés miatt a kliens és a DC órája közötti eltérés nem haladhatja meg az **5 percet**.
5. **Kliens gépnév:** Állíts be egyértelmű, legfeljebb 15 karakteres NetBIOS-kompatibilis gépnevet:
   ```bash
   sudo hostnamectl set-hostname workstation01.samdom.local
   ```

---

## 3. Csomagok telepítése

### Hivatalos tárolókból

```bash
sudo pacman -Syu sssd krb5 bind openldap
```

### AUR csomagok (`realmd` és `adcli`)

A `realmd` és az `adcli` az Arch/Manjaro aktuális tárolóállapotától függően az AUR-ból telepíthetők (pl. `yay` vagy `paru` segítségével):

```bash
yay -S realmd adcli
```

### Ellenőrzés

```bash
which realm adcli sssd
```

Mindhárom parancsnak vissza kell adnia a bináris elérési útját (pl. `/usr/bin/realm`).

---

## 4. DNS és időszinkronizáció ellenőrzése

Ellenőrizd, hogy a rendszerórád szinkronizálva van-e, és a DNS megfelelően feloldja-e a tartományi SRV rekordokat:

```bash
# Időszinkron állapot
timedatectl status

# SRV rekordok ellenőrzése
host -t SRV _ldap._tcp.samdom.local
host -t SRV _kerberos._tcp.samdom.local

# Tartomány felderítése
realm discover samdom.local
```

### Elvárt kimenet (`realm discover`)

```text
samdom.local
  type: kerberos
  realm-name: SAMDOM.LOCAL
  domain-name: samdom.local
  configured: no
  server-software: active-directory
  client-software: sssd
  required-package: sssd-tools
  required-package: sssd
  required-package: adcli
  required-package: samba-common-tools
```

---

## 5. Csatlakozás a tartományhoz (`realm join`)

Léptesd be a gépet a Samba AD DC tartományba a domain admin fiókkal:

```bash
sudo realm join -U Administrator samdom.local
```

Add meg az `Administrator` jelszavát, amikor a rendszer kéri.

> **Tipp:** Ha egy konkrét Organizational Unit (OU) alá szeretnéd felvenni a gépet:
> ```bash
> sudo realm join -U Administrator --computer-ou="OU=Linux,OU=Workstations,DC=samdom,DC=local" samdom.local
> ```

### Ellenőrzés

```bash
realm list
```

A kimenetben szerepelnie kell a `configured: kerberos-member` sornak.

---

## 6. SSSD konfigurálása (`/etc/sssd/sssd.conf`)

A `realm join` automatikusan létrehozza az `/etc/sssd/sssd.conf` fájlt. Finomhangoljuk az Arch/Manjaro környezethez:

```ini
[sssd]
domains = samdom.local
config_file_version = 2
services = nss, pam

[domain/samdom.local]
default_shell = /bin/bash
krb5_store_password_if_offline = True
cache_credentials = True
krb5_realm = SAMDOM.LOCAL
realmd_tags = manages-system joined-with-adcli
id_provider = ad
ad_domain = samdom.local
ldap_id_mapping = True
access_provider = ad

# Felhasználónevek formátuma:
# True  -> felhasznalo@samdom.local (biztonságosabb többtartományos környezetben)
# False -> felhasznalo (egyszerűbb bejelentkezés egyetlen tartomány esetén)
use_fully_qualified_names = True
fallback_homedir = /home/%u@%d

# Ha use_fully_qualified_names = False, az alábbit használd:
# fallback_homedir = /home/%u
```

### Kötelező jogosultságok beállítása

Az SSSD biztonsági okokból **nem indul el**, ha a konfigurációs fájl jogosultsága nem `600` és tulajdonosa nem `root:root`:

```bash
sudo chown root:root /etc/sssd/sssd.conf
sudo chmod 600 /etc/sssd/sssd.conf
sudo systemctl enable --now sssd
```

---

## 7. NSS és PAM beállítása

Arch és Manjaro alatt a `realmd` nem minden esetben frissíti automatikusan az NSS és PAM konfigurációkat, ezért ezeket ellenőrizni és beállítani kell.

### 7.1. `/etc/nsswitch.conf`

Add hozzá az `sss` forrást a `passwd`, `group` és `shadow` sorokhoz:

```text
passwd: files sss systemd
group:  files sss systemd
shadow: files sss systemd
```

### 7.2. `/etc/pam.d/system-auth`

> **Fontos:** Mindig készíts biztonsági mentést a módosítás előtt (`sudo cp /etc/pam.d/system-auth /etc/pam.d/system-auth.bak`), és hagyj nyitva egy aktív `root` terminált tesztelés közben, hogy elkerüld a kizárást!

Ellenőrizd, hogy a `pam_sss.so` modul szerepel-e az `auth`, `account`, `password` és `session` blokkokban, valamint add hozzá a `pam_mkhomedir.so` modult az automatikus home könyvtár létrehozásához:

```text
#%PAM-1.0

auth      required  pam_faillock.so      preauth
auth      [success=1 default=bad] pam_unix.so try_first_pass nullok
auth      [default=die] pam_faillock.so  authfail
auth      optional  pam_permit.so
auth      required  pam_env.so
auth      required  pam_faillock.so      authsucc
auth      sufficient pam_sss.so          forward_pass

account   required  pam_faillock.so
account   required  pam_unix.so
account   sufficient pam_localuser.so
account   sufficient pam_sss.so
account   required  pam_permit.so

password  required  pam_unix.so          try_first_pass nullok sha512 shadow
password  sufficient pam_sss.so          use_authtok
password  required  pam_deny.so

session   required  pam_limits.so
session   required  pam_unix.so
session   optional  pam_sss.so
session   optional  pam_mkhomedir.so     skel=/etc/skel umask=0077
```

*(Ha a rendszeredben más `auth` sorrend van, a lényeg, hogy a `pam_unix.so` ne tiltsa le a továbblépést a `pam_sss.so` felé helyi fiók hiányában.)*

---

## 8. Belépési korlátozások, SSH és `sudo` jogosultságok

### 8.1. Belépés engedélyezése csak adott AD csoportnak

Alapértelmezésben a `realm` minden tartományi felhasználót beengedhet. Szűkítsd a kört pl. a `Linux Users` csoportra:

```bash
sudo realm deny --all
sudo realm permit -g "Linux Users@samdom.local"
```

### 8.2. `sudo` jogosultság AD csoportnak

Hozz létre egy drop-in fájlt a `visudo` segítségével:

```bash
sudo visudo -f /etc/sudoers.d/ad-admins
```

Tartalom (a szóközöket a csoportnévben `\ ` karakterrel kell escapelni):

```text
%domain\ admins@samdom.local ALL=(ALL:ALL) ALL
%linux\ admins@samdom.local  ALL=(ALL:ALL) ALL
```

*(Ha `use_fully_qualified_names = False` van beállítva, hagyd el a `@samdom.local` részt.)*

---

## 9. Ellenőrzés és tesztelés

Futtasd az alábbi parancsokat a működés igazolásához:

```bash
# 1. SSSD szolgáltatás állapota
systemctl status sssd

# 2. Tartományi felhasználó lekérdezése
id felhasznalo@samdom.local
getent passwd felhasznalo@samdom.local

# 3. Kerberos jegy tesztelése
kinit felhasznalo@SAMDOM.LOCAL
klist

# 4. SSH és home könyvtár létrehozás tesztelése
ssh felhasznalo@samdom.local@localhost
ls -la /home/
```

---

## 10. Hibakeresés (Troubleshooting)

| Jelenség | Lehetséges ok és megoldás |
| :--- | :--- |
| `realm discover` nem találja a domént | A DNS nem a Samba AD DC-re mutat. Ellenőrizd az `/etc/resolv.conf` fájlt és a `systemd-resolved` állapotát. |
| `realm join` hiba: `Clock skew too great` | A kliens és a DC órája eltér. Szinkronizáld: `sudo timedatectl set-ntp true`. |
| `sssd.service` nem indul el | Ellenőrizd a jogosultságokat (`chmod 600 /etc/sssd/sssd.conf`) és futtasd: `sudo sssctl config-check`. |
| `id` parancs nem ad vissza semmit | Töröld az SSSD gyorsítótárat: `sudo sss_cache -E && sudo systemctl restart sssd`. |
| Részletes naplózás | Indítsd el teszteléshez hibakereső módban: `sudo sssd -i -d 7` vagy nézd a `journalctl -u sssd -f` kimenetét. |

---

## Eltávolítás / Kilépés a tartományból

Ha el szeretnéd távolítani a gépet a Samba AD DC-ből:

```bash
sudo realm leave -U Administrator samdom.local
sudo systemctl disable --now sssd
```