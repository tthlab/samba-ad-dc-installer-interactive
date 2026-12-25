# Linux + Samba AD DC Integrációs Kisokos (Rendszergazdai Puskás)

Gyorsreferencia vegyes, de kizárólag Linux kliensekkel és szerverekkel működő **Samba AD DC** környezethez.

---

## 1. Architektúra: Melyik gépre mi való?

| Szerepkör | Ajánlott stack | Miért? |
| :--- | :--- | :--- |
| **Samba AD DC** | Samba AD DC | Címtár, Kerberos KDC, LDAP, DNS (`SRV` rekordok). Ne fusson rajta fájlmegosztás. |
| **Kubuntu / Linux munkaállomás** | `realmd` + `SSSD` | Gyors beüzemelés, jó offline cache, `displayName` (GECOS) támogatás, `realm permit`. |
| **Member fájlszerver (SMB)** | `Samba` + `Winbind` | Natív SMB/CIFS ACL-ek. **Ne futtass rajta SSSD-t!** |

---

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

---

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
| :--- | :--- | :--- |
| **Általános munkaállomás** | `5400`–`7200` (1,5–2 óra) | `300` (5 perc) |
| **Laptop / VPN / szakaszos net** | `14400`–`86400` (4–24 óra) | `300`–`600` (5–10 perc) |
| **Teszt / lab (gyakori váltás)** | `900`–`1800` (15–30 perc) | `60`–`120` (1–2 perc) |

---

## 4. `sss_cache` és célzott frissítés

Az `sss_cache` **nem töröl** és **nincs időzítése**: csak *lejártnak jelöli* a bejegyzést, a tényleges frissítés a következő lekérdezéskor (`id`, `getent`) történik.

| Cél | Parancs |
| :--- | :--- |
| **Egy felhasználó frissítése** | `sudo sss_cache -u kovacs.peter -d srv.world` |
| **Egy csoport frissítése** | `sudo sss_cache -g "domain admins" -d srv.world` |
| **Minden bejegyzés lejáratása** | `sudo sss_cache -E` *(csak végső esetben)* |
| **Újratöltés kikényszerítése** | `getent passwd kovacs.peter` / `id kovacs.peter` |
| **Konfig ellenőrzés** | `sudo sssctl config-check` |
| **Domain státusz** | `sudo sssctl domain-status srv.world` |

---

## 5. Gyors hibakeresési checklist

1. **Időszinkron:** `timedatectl status` (Kerberos max. 5 perc eltérést tűr!).
2. **DNS SRV rekordok:** `host -t SRV _ldap._tcp.srv.world` és `host -t SRV _kerberos._tcp.srv.world`.
3. **Kerberos jegy:** `kinit Administrator` majd `klist`.
4. **NSS / `displayName` ellenőrzés:** `getent passwd <felhasznalo>` (a 5. mező a GECOS/`displayName`).
5. **SSSD újraindítás:** `sudo systemctl restart sssd`.