# Arch / Manjaro csatlakoztatása Samba AD DC-hez (Samba + Winbind)

Ez a dokumentáció lépésről lépésre bemutatja, hogyan csatlakoztatható egy **Arch Linux** vagy **Manjaro** (illetve más Arch-alapú, pl. EndeavourOS, Garuda) munkaállomás vagy fájlszerver egy **Samba Active Directory Domain Controller (AD DC)** tartományhoz **Samba + Winbind** használatával.

> **Mikor válaszd ezt a megoldást?**
> Ez a hivatalosan támogatott Samba-vonal. Különösen ajánlott, ha a gépen **helyi SMB/CIFS fájlmegosztásokat** is üzemeltetsz Windows ACL támogatással, vagy ha kerülni szeretnéd az AUR csomagok (`realmd`, `adcli`) használatát.

## Tartalomjegyzék

 1. [Környezeti változók és példaadatok](#1-környezeti-változók-és-példaadatok)
 2. [Előfeltételek](#2-előfeltételek)
 3. [Csomagok telepítése](#3-csomagok-telepítése)
 4. [DNS és időszinkronizáció ellenőrzése](#4-dns-és-időszinkronizáció-ellenőrzése)
 5. [Kerberos beállítása (`/etc/krb5.conf`)](#5-kerberos-beállítása-etckrb5conf)
 6. [Samba konfigurálása (`/etc/samba/smb.conf`)](#6-samba-konfigurálása-etcsambasmbconf)
 7. [Csatlakozás a tartományhoz (`net ads join`)](#7-csatlakozás-a-tartományhoz-net-ads-join)
 8. [NSS, PAM és szolgáltatások](#8-nss-pam-és-szolgáltatások)
 9. [Belépési korlátozások és `sudo` jogosultságok](#9-belépési-korlátozások-és-sudo-jogosultságok)
10. [Ellenőrzés és tesztelés](#10-ellenőrzés-és-tesztelés)
11. [Hibakeresés (Troubleshooting)](#11-hibakeresés-troubleshooting)

## 1. Környezeti változók és példaadatok

| Paraméter | Példaérték |
| :--- | :--- |
| **DNS tartomány (Domain)** | `samdom.local` |
| **Kerberos Realm** | `SAMDOM.LOCAL` |
| **NetBIOS Workgroup** | `SAMDOM` |
| **Samba AD DC IP-címe** | `192.168.1.10` |
| **Tartományi rendszergazda** | `Administrator` |
| **Kliens gépnév (FQDN)** | `workstation01.samdom.local` |

## 2. Előfeltételek

1. **Rendszerfrissítés:** Arch és Manjaro alatt mindig teljes frissítést (`-Syu`) futtass, kerüld a részleges frissítéseket (`pacman -Sy <csomag>`).
2. **Hálózat és DNS:** A gép elsődleges DNS-szervere a Samba AD DC legyen (`192.168.1.10`).
3. **Időszinkron:** A Kerberos miatt a kliens és a DC órája közötti eltérés nem haladhatja meg az **5 percet**.
4. **Gépnév:** Legfeljebb 15 karakteres, NetBIOS-kompatibilis gépnév beállítása:
   ```bash
   sudo hostnamectl set-hostname workstation01.samdom.local
   ```

## 3. Csomagok telepítése

Minden szükséges csomag elérhető a hivatalos Arch és Manjaro tárolókban (nincs szükség AUR-ra):

```bash
sudo pacman -Syu samba smbclient cifs-utils krb5 bind
```

## 4. DNS és időszinkronizáció ellenőrzése

```bash
# Időszinkron állapota
timedatectl status

# SRV rekordok ellenőrzése
host -t SRV _ldap._tcp.samdom.local
host -t SRV _kerberos._tcp.samdom.local
```

## 5. Kerberos beállítása (`/etc/krb5.conf`)

Szerkeszd (vagy hozd létre) az `/etc/krb5.conf` fájlt:

```ini
[libdefaults]
    default_realm = SAMDOM.LOCAL
    dns_lookup_realm = false
    dns_lookup_kdc = true
```

### Kerberos jegy tesztelése

```bash
kinit Administrator@SAMDOM.LOCAL
klist
```

A `klist` parancsnak érvényes `krbtgt/SAMDOM.LOCAL@SAMDOM.LOCAL` jegyet kell mutatnia.

## 6. Samba konfigurálása (`/etc/samba/smb.conf`)

Készíts biztonsági mentést a meglévő fájlról (ha van), majd állítsd be az `/etc/samba/smb.conf` tartalmát `domain member` módra:

```ini
[global]
   workgroup = SAMDOM
   realm = SAMDOM.LOCAL
   security = ADS

   # Winbind alapbeállítások
   winbind enum users = yes
   winbind enum groups = yes
   winbind use default domain = yes
   winbind refresh tickets = yes

   # Alapértelmezett shell és home könyvtár
   template shell = /bin/bash
   template homedir = /home/%D/%U

   # ID-leképezés (RID backend - konzisztens UID/GID minden kliensen)
   idmap config * : backend = tdb
   idmap config * : range = 3000-7999
   idmap config SAMDOM : backend = rid
   idmap config SAMDOM : range = 10000-999999

   # Kerberos és naplózás
   kerberos method = secrets and keytab
   dedicated keytab file = /etc/krb5.keytab
```

### Konfiguráció ellenőrzése

```bash
testparm -s
```

A parancsnak hibaüzenet nélkül kell lefutnia.

## 7. Csatlakozás a tartományhoz (`net ads join`)

Léptesd be a gépet a Samba AD DC tartományba:

```bash
sudo net ads join -U Administrator
```

Add meg az `Administrator` jelszavát.

### Csatlakozás ellenőrzése

```bash
sudo net ads testjoin
```

Elvárt kimenet: `Join is OK`

## 8. NSS, PAM és szolgáltatások

### 8.1. `/etc/nsswitch.conf`

Add hozzá a `winbind` forrást a `passwd` és `group` sorokhoz (**a `shadow` sorhoz ne add hozzá!**):

```text
passwd: files winbind systemd
group:  files winbind systemd
shadow: files systemd
```

### 8.2. `/etc/pam.d/system-auth`

> **Fontos:** Készíts biztonsági mentést (`sudo cp /etc/pam.d/system-auth /etc/pam.d/system-auth.bak`), és tarts nyitva egy `root` terminált a tesztelés idejére!

Add hozzá a `pam_winbind.so` modult és a `pam_mkhomedir.so` modult az automatikus home könyvtár létrehozáshoz:

```text
#%PAM-1.0

auth      required   pam_faillock.so      preauth
auth      [success=1 default=bad] pam_unix.so try_first_pass nullok
auth      [default=die] pam_faillock.so   authfail
auth      optional   pam_permit.so
auth      required   pam_env.so
auth      required   pam_faillock.so      authsucc
auth      sufficient pam_winbind.so       use_first_pass

account   required   pam_faillock.so
account   required   pam_unix.so
account   sufficient pam_localuser.so
account   sufficient pam_winbind.so
account   required   pam_permit.so

password  required   pam_unix.so          try_first_pass nullok sha512 shadow
password  sufficient pam_winbind.so       use_authtok
password  required   pam_deny.so

session   required   pam_limits.so
session   required   pam_unix.so
session   optional   pam_winbind.so
session   optional   pam_mkhomedir.so     skel=/etc/skel umask=0077
```

### 8.3. Szolgáltatások engedélyezése és indítása

```bash
sudo systemctl enable --now winbind smb
```

*(Ha a gép nem oszt meg helyi mappákat, elegendő csak a `winbind` szolgáltatást engedélyezni.)*

## 9. Belépési korlátozások és `sudo` jogosultságok

### `sudo` jogosultság AD csoportnak

```bash
sudo visudo -f /etc/sudoers.d/ad-admins
```

Tartalom:

```text
%domain\ admins ALL=(ALL:ALL) ALL
%linux\ admins  ALL=(ALL:ALL) ALL
```

*(Mivel `winbind use default domain = yes` van beállítva, nem kell a `SAMDOM\` előtag.)*

## 10. Ellenőrzés és tesztelés

```bash
# 1. Trust kapcsolat ellenőrzése
wbinfo -t

# 2. Felhasználók és csoportok listázása
wbinfo -u
wbinfo -g

# 3. NSS feloldás tesztelése
getent passwd felhasznalo
id felhasznalo

# 4. SSH és home könyvtár teszt
ssh felhasznalo@localhost
```

## 11. Hibakeresés (Troubleshooting)

| Jelenség | Lehetséges ok és megoldás |
| :--- | :--- |
| `net ads join` hiba: `DNS update failed` | Ellenőrizd a gép FQDN-jét (`/etc/hosts`, `hostnamectl`) és hogy a DNS a DC-re mutat-e. |
| `Clock skew too great` | Szinkronizáld az órát: `sudo timedatectl set-ntp true`. |
| `wbinfo -u` működik, de `getent passwd` üres | Ellenőrizd az `/etc/nsswitch.conf` fájlt és az `idmap config` tartományokat az `smb.conf`-ban. |
| Részletes Winbind naplózás | `journalctl -u winbind -f` vagy az `smb.conf`-ban `log level = 3`. |

## Eltávolítás / Kilépés a tartományból

```bash
sudo net ads leave -U Administrator
sudo systemctl disable --now winbind smb
```