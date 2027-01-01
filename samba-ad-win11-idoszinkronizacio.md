# Samba AD DC és Windows 11 időszinkronizációs hiba (Local CMOS Clock) elhárítása

## Probléma leírása
A Windows 11 kliens a `w32tm /monitor` paranccsal látja a Samba AD DC szervert, azonban a tényleges időszinkronizálás továbbra is a saját CMOS órájáról (`Local CMOS Clock`) történik. 

Ennek oka, hogy a `w32tm /monitor` csak az alapvető NTP elérhetőséget (UDP 123) ellenőrzi, míg a tartományba léptetett Windows kliensek **hitelesített NTP-t (`NTP signd`)** várnak el. Ha a kliens nem domain hierarchiára (`NT5DS`) van állítva, vagy a szerveren az NTP aláírás nincs megfelelően konfigurálva, a kliens elutasítja a szerver válaszát és visszavált a helyi órára.

---

## 1. Windows 11 kliens beállítása

Futtasd az alábbi parancsokat **Adminisztrátori jogú** Command Promptban vagy PowerShellben a domain alapú szinkronizálás kényszerítéséhez és a beragadt beállítások törléséhez:

```cmd
net stop w32time
w32tm /unregister
w32tm /register
net start w32time
w32tm /config /syncfromflags:domhier /update
net stop w32time && net start w32time
w32tm /resync /force
```

### Forrás ellenőrzése
```cmd
w32tm /query /source
```
*(Ha itt továbbra is a `Local CMOS Clock` jelenik meg, folytasd a szerveroldali ellenőrzéssel.)*

---

## 2. Samba AD DC szerver ellenőrzése (Chrony / NTPD)

A Samba egy speciális Unix socketen keresztül írja alá az NTP csomagokat.

### 1. Samba konfiguráció (`smb.conf`)
Győződj meg róla, hogy a `[global]` szekcióban nincs letiltva az NTP aláírás, és a socket könyvtár elérhető.

### 2. Chrony beállítása és jogosultságok
Ha `chrony`-t használsz a szerveren:

1. Nyisd meg a `/etc/chrony/chrony.conf` fájlt, és ellenőrizd, hogy szerepel-e benne az alábbi sor:
   ```text
   ntpsigndsocket /var/lib/samba/ntp_signd
   ```

2. Állítsd be a megfelelő könyvtárjogosultságokat, hogy a chrony démon hozzáférjen a Samba sockethez:
   ```bash
   chown root:_chrony /var/lib/samba/ntp_signd
   chmod 750 /var/lib/samba/ntp_signd
   ```
   *(Megjegyzés: Debian/Ubuntu rendszereken a felhasználó általában `_chrony`, míg RHEL/CentOS alapú rendszereken `chrony`.)*

3. Indítsd újra a szolgáltatásokat a szerveren:
   ```bash
   systemctl restart chrony
   systemctl restart samba-ad-dc
   ```

---

## 3. Részletes hibakeresés a kliensen

Ha a probléma továbbra is fennáll, kérd le a részletes szinkronizációs állapotot a kliensen:

```cmd
w32tm /query /status /verbose
```

Ellenőrizd a **`Last Sync Error`** sort – ez megmutatja a pontos okot, amiért a kliens elutasítja a szerver válaszát (például DNS feloldási hiba vagy hitelesítési probléma).
