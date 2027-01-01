# Samba AD DC (Rocky Linux) és Windows 11 időszinkronizációs hiba (Local CMOS Clock) elhárítása

## Probléma leírása
A Windows 11 kliens a `w32tm /monitor` paranccsal látja a Samba AD DC szervert (és a szerveren a `chronyc clients` is listázza a klienst), azonban a tényleges időszinkronizálás továbbra is a kliens saját CMOS órájáról (`Local CMOS Clock`) történik.

Ennek oka, hogy a tartományba léptetett Windows kliensek **hitelesített NTP-t (`NTP signd`)** várnak el. A hiba mögött általában az alábbi három tényező valamelyike (vagy ezek kombinációja) áll:
1. A kliens nincs domain hierarchiára (`NT5DS`) állítva.
2. A `chronyd` démonnak nincs megfelelő fájlrendszeri jogosultsága a Samba `ntp_signd` socketjéhez.
3. Rocky Linux / RHEL rendszereken az **SELinux** blokkolja a `chronyd` írási/csatlakozási hozzáférését a Samba socket fájljához (`avc: denied { write } ... tcontext=system_u:object_r:samba_var_t:s0 tclass=sock_file`).

---

## 1. Samba AD DC szerver beállítása (Rocky Linux + Chrony)

### 1.1. A Samba `ntp_signd` socket útvonalának ellenőrzése
Győződj meg róla, hogy hol található a Samba NTP aláíró socket könyvtára:
```bash
find / -name "ntp_signd" 2>/dev/null
```
*(Alapértelmezett útvonal: `/var/lib/samba/ntp_signd`)*

### 1.2. Chrony konfiguráció (`/etc/chrony.conf`)
Nyisd meg a `/etc/chrony.conf` fájlt, és ellenőrizd, hogy szerepel benne a socket útvonala, valamint a helyi hálózat engedélyezése:
```text
ntpsigndsocket /var/lib/samba/ntp_signd
allow 192.168.1.0/24
```
*(Megjegyzés: Ha a szerver nincs külső internetes NTP forráshoz szinkronizálva, érdemes hozzáadni a `local stratum 10` sort is, hogy a Windows kliensek elfogadják megbízható időforrásként.)*

### 1.3. Könyvtárjogosultságok beállítása
Rocky Linux alatt a démon a `chrony` felhasználó és csoport alatt fut (aláhúzás nélkül):
```bash
chown root:chrony /var/lib/samba/ntp_signd
chmod 750 /var/lib/samba/ntp_signd
```

### 1.4. SELinux szabály generálása és betöltése
Ha az SELinux `Enforcing` módban van, blokkolni fogja a `chronyd` kommunikációját a Samba sockettel. Ellenőrizd a tiltásokat:
```bash
ausearch -m avc -c chronyd -ts recent
```

Generálj és tölts be egy célzott SELinux modult a napló alapján (szükség esetén telepítsd előtte a `policycoreutils-python-utils` csomagot):
```bash
ausearch -m avc -c chronyd | audit2allow -M chrony-samba-ntp
semodule -i chrony-samba-ntp.pp
```

### 1.5. Szolgáltatások újraindítása
```bash
systemctl restart chronyd
systemctl restart samba-ad-dc
```

---

## 2. Windows 11 kliens beállítása

Futtasd az alábbi parancsokat **Adminisztrátori jogú** Command Promptban vagy PowerShellben a domain alapú szinkronizálás kényszerítéséhez:

```cmd
net stop w32time
w32tm /unregister
w32tm /register
net start w32time
w32tm /config /syncfromflags:domhier /update
net stop w32time && net start w32time
w32tm /resync /force
```

---

## 3. Ellenőrzés és diagnosztika

### Kliens oldalon (Windows 11)
Ellenőrizd, hogy a forrás átállt-e a Samba AD DC szerver nevére:
```cmd
w32tm /query /source
```

Részletes állapot és esetleges szinkronizációs hibakódok lekérdezése:
```cmd
w32tm /query /status /verbose
```

### Szerver oldalon (Rocky Linux)
A csatlakozott kliensek és a szerver saját szinkronizációs állapotának ellenőrzése:
```bash
chronyc clients
chronyc tracking
```
