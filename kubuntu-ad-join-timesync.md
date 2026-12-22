# Kubuntu csatlakoztatása Active Directoryhoz (realmd + sssd)

A példában a tartomány `example.lan`, a domain controller (DC) `dc01.example.lan`, a Windows-tartománynév `EXAMPLE`. Cseréld ezeket a saját környezetedre.

---

## 0. Előfeltételek

| Követelmény | Ellenőrzés |
|---|---|
| A kliens DNS-e a DC-re mutat | `resolvectl status` vagy `nslookup example.lan` |
| Hálózati kapcsolat a DC-vel | `ping dc01.example.lan` |
| Időszinkron (Kerberos: max. 5 perc eltérés) | `timedatectl` → *System clock synchronized: yes* |
| Egyedi, érvényes hostname | `hostnamectl` |
| Van AD-joinolási jogosultságú felhasználó | pl. `Administrator` |

Hostname beállítása, ha szükséges:

```bash
sudo hostnamectl set-hostname kubuntu-pc01
```

---

## 0.1 Időszinkron beállítása (DC-hez igazítva)

A Kerberos hitelesítéshez a kliens és a DC órája legfeljebb 5 perccel térhet el. Az AD-ben a PDC emulator a tartomány hiteles időforrása, ezért a kliensnek is a DC-től érdemes időt kérnie. A `timedatectl` önmagában nem elég, mert csak azt mutatja, hogy a gép szinkronizál-e valamilyen NTP-forrásra, azt nem, hogy a forrás a DC.

Két lehetőség van, elég az egyik.

**A) `systemd-timesyncd` (a Kubuntu alapértelmezettje):**

```bash
sudoedit /etc/systemd/timesyncd.conf
```

```ini
[Time]
NTP=dc01.example.lan
```

```bash
sudo systemctl restart systemd-timesyncd
timedatectl timesync-status
```

**B) `chrony`:** telepítsd, és tiltsd le a timesyncd-t, mert a kettő ütközik:

```bash
sudo apt install -y chrony
sudo systemctl disable --now systemd-timesyncd
```

`/etc/chrony/chrony.conf` elejére:

```
server dc01.example.lan iburst
```

```bash
sudo systemctl restart chrony
chronyc sources
chronyc tracking
```

A DC-n az UDP 123-as portnak nyitva kell lennie a kliens felé. Ellenőrzés: `timedatectl` → *System clock synchronized: yes*, és a forrás a `dc01.example.lan`.

---

## 1. Csomagok telepítése

```bash
sudo apt update
sudo apt install -y realmd sssd sssd-tools libnss-sss libpam-sss \
    adcli samba-common-bin oddjob oddjob-mkhomedir packagekit krb5-user
```

> A `krb5-user` telepítése közben a kérdéseknél a realm nevét add meg: `EXAMPLE.LAN`. Ha nem kéri, nem baj, a `realm join` a `/etc/krb5.conf`-ot is beállítja.

---

## 2. A tartomány felderítése

```bash
realm discover example.lan
```

Elvárt kimenet: a tartomány neve, `type: kerberos`, `server-software: active-directory`. Ha nincs eredmény, a DNS vagy a hálózat a hibás (lásd a 0. pontot).

---

## 3. Csatlakozás a tartományhoz

```bash
sudo realm join -U Administrator example.lan
```

Opcionális, konkrét OU-ba helyezéshez:

```bash
sudo realm join -U Administrator --computer-ou="OU=Linux,OU=Workstations,DC=example,DC=lan" example.lan
```

Ellenőrzés:

```bash
realm list
```

Várt kimenet: `configured: kerberos-member`, `server-software: active-directory`, `login-formats`, `login-policy: allow-realm-logins`.

---

## 4. sssd konfiguráció ellenőrzése és finomhangolása

A `realm join` létrehozza a `/etc/sssd/sssd.conf` fájlt. Ellenőrizd, majd igazítsd az alábbi mintához:

```ini
[sssd]
domains = example.lan
config_file_version = 2
services = nss, pam

[domain/example.lan]
default_shell = /bin/bash
krb5_store_password_if_offline = True
cache_credentials = True
use_fully_qualified_names = False
fallback_homedir = /home/%u
access_provider = ad
ad_domain = example.lan
krb5_realm = EXAMPLE.LAN
realmd_tags = manages-system joined-with-adcli
id_provider = ad
ldap_id_mapping = True
```

Fontos beállítások:

- `use_fully_qualified_names = False`: rövid felhasználónévvel lehet bejelentkezni (`anna`, nem `anna@example.lan`).
- `fallback_homedir = /home/%u`: a home könyvtár `/home/anna` lesz. A `/home/%u@%d` formátum a teljes névvel együtt használható.
- `ldap_id_mapping = True`: az AD SID-ek automatikusan UID/GID-ekre képződnek le. Több gépen más-más UID-t ad, ezért a home-ok fájlrendszeren belüli egyezése nem garantált. Ha ez gond, használj `ldap_id_mapping = False`-t és RFC2307 attribútumokat az AD-ben.

Jogosultságok, sssd újraindítás:

```bash
sudo chmod 600 /etc/sssd/sssd.conf
sudo systemctl restart sssd
sudo systemctl enable sssd
```

---

## 5. NSS és PAM beállítás

Ellenőrizd, hogy a `/etc/nsswitch.conf` tartalmazza az `sss` bejegyzést:

```bash
grep -E '^(passwd|group|shadow|sudoers)' /etc/nsswitch.conf
```

Kell lennie például: `passwd: files systemd sss`, `group: files systemd sss`.

Ha hiányzik, adj hozzá `sss`-t a `passwd`, `group`, `shadow` és `sudoers` sorokhoz.

Home könyvtár automatikus létrehozása bejelentkezéskor:

```bash
sudo pam-auth-update --enable mkhomedir
```

---

## 6. Hozzáférés korlátozása (opcionális, ajánlott)

Alapértelmezetten minden AD-felhasználó be tud lépni. Korlátozáshoz:

```bash
# Csak egy csoport léphet be
sudo realm deny --all
sudo realm permit -g "Linux-Users"

# Konkrét felhasználó engedélyezése
sudo realm permit anna@example.lan
```

---

## 7. Sudo jogosultság AD-csoportnak

Ne szerkeszd közvetlenül a sudoers fájlt. Használj drop-in fájlt:

```bash
sudo visudo -f /etc/sudoers.d/ad-admins
```

Tartalma (a csoportnév a tartomány „rövid” nevével, mert `use_fully_qualified_names = False`):

```
%linux-admins ALL=(ALL:ALL) ALL
```

Ellenőrzés új bejelentkezéssel: `sudo -l -U anna`.

---

## 8. Ellenőrzés

```bash
# Felhasználó feloldása
id anna
getent passwd anna
getent group "linux-admins"

# Domain státusz
sudo sssctl domain-status example.lan
sudo sssctl user-checks anna

# Bejelentkezés tesztelése
su - anna
```

Grafikus bejelentkezés (SDDM) esetén a felhasználónév lehet `anna` vagy `EXAMPLE\anna`.

---

## 9. Hibaelhárítás

| Tünet | Ellenőrzés / megoldás |
|---|---|
| `realm discover` nem talál semmit | DNS (`nslookup -type=SRV _ldap._tcp.example.lan`), hálózat, tűzfal |
| `realm join` hibát ad | Admin jelszó, időszinkron, hostname, OU jogosultság, `journalctl -xe` |
| `id anna` nem működik | `nsswitch.conf`, `systemctl status sssd`, `sss_cache -E` (cache törlése) |
| Bejelentkezés sikertelen | `journalctl -u sssd -f`, `sudo sssctl domain-status example.lan` |
| Részletes sssd debug | `sudo sssd -i --debug-level=6` (interaktív mód, Ctrl+C a kilépéshez) |
| Csatlakozás „Kerberos clock skew” hibával | `sudo timedatectl set-ntp true`, óra szinkronizálása |
| Gép törlése az AD-ből és újracsatlakozás | `sudo realm leave -U Administrator example.lan`, majd újra `realm join` |

Hasznos naplók:

```bash
journalctl -u sssd -b
journalctl -u realmd -b
```

---

## Összefoglaló parancssor

```bash
sudo apt install -y realmd sssd sssd-tools libnss-sss libpam-sss adcli samba-common-bin oddjob oddjob-mkhomedir packagekit krb5-user
realm discover example.lan
sudo realm join -U Administrator example.lan
sudo pam-auth-update --enable mkhomedir
sudo chmod 600 /etc/sssd/sssd.conf && sudo systemctl restart sssd
id anna
```
