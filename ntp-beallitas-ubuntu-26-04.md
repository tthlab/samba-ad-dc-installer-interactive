# NTP beállítása Ubuntu 26.04 rendszeren

Ez az útmutató bemutatja, hogyan állíthatod be az idő-szinkronizációt (NTP) Ubuntu 26.04 alatt, grafikus felületen és parancssorból egyaránt. A cikk a LinuxConfig oldalának tartalma alapján, saját szavaimmal készült.

## Tartalomjegyzék

1. Az alapok: mit használ az Ubuntu 26.04
2. Beállítás grafikus felületen (GNOME)
3. Beállítás parancssorból Chronyvel
4. Alternatíva: systemd-timesyncd
5. Azonnali órabeállítás kézzel
6. Hibaelhárítás
7. Gyakori kérdések

---

## Követelmények

- Ubuntu 26.04 (Resolute Raccoon)
- Chrony 4.7 (alapból telepítve van)
- Root jogosultság, vagy `sudo` használata

A példákban a `$` jel normál felhasználói parancsot, a `#` jel rendszergazdai jogot igénylő parancsot jelöl. Utóbbit `sudo` előtaggal futtasd.

---

## 1. Az alapok: mit használ az Ubuntu 26.04

Az NTP (Network Time Protocol) a rendszeróra pontosságát tartja fenn távoli időszerverekhez igazodva. Ubuntu 25.10 óta a Chrony váltotta fel a systemd-timesyncd-t alapértelmezett időszinkron-szolgáltatásként.

A Chrony gyorsabban szinkronizál induláskor, jobban kezeli a szakadozó hálózati kapcsolatot, és támogatja a **NTS (Network Time Security)** protokollt. Az NTS titkosítja és hitelesíti az időforgalmat, így védi a rendszert az időhamisítással szemben. Ubuntu 26.04-ben az NTS alapból be van kapcsolva; az alapértelmezett szerverek az `1.ntp.ubuntu.com` – `4.ntp.ubuntu.com` címek.

Az alapértelmezett beállítás itt található:

```
/etc/chrony/sources.d/ubuntu-ntp-pools.sources
```

A legtöbb felhasználónak nincs szüksége módosításra: a szinkronizáció a telepítés után automatikusan elindul. Érdemes viszont saját beállítást készíteni, ha belső (céges) időszervert szeretnél használni, vagy a hálózatod blokkolja az Ubuntu NTS-szervereit.

---

## 2. Beállítás grafikus felületen (GNOME)

1. Nyisd meg a **Beállításokat** (Settings) a jobb felső sarokban lévő rendszermenüből, vagy keress rá az Activities áttekintőben.
2. A bal oldali menüben, a *Rendszer* részben válaszd a **Dátum és idő** (Date & Time) pontot.
3. Kapcsold be az **Automatikus dátum és idő** (Automatic Date & Time) kapcsolót. Ekkor a Chrony az alapértelmezett NTS-szerverekkel szinkronizál.
4. Ha a helyi időzónát automatikusan szeretnéd felismertetni, az **Automatikus időzóna** kapcsolót is engedélyezd; különben válaszd ki kézzel a listából.

> **Fontos:** a grafikus módszer csak az alapértelmezett szervereket használja. Saját időszerver megadásához a parancssori módszert kell követned.

---

## 3. Beállítás parancssorból Chronyvel

### 3.1 Aktuális állapot ellenőrzése

```
$ timedatectl status
```

A kimenetben a *System clock synchronized: yes* és az *NTP service: active* sorok jelzik, hogy az órád szinkronban van.

Részletesebb információért:

```
$ chronyc tracking
```

Ez megmutatja az aktuális időforrást, a pontosságot és az óra eltérését.

### 3.2 Időforrások listázása

```
$ chronyc sources
```

A `^*` jelölés azt a forrást mutatja, amelyhez a rendszer éppen igazodik.

### 3.3 NTS hitelesítés ellenőrzése

```
$ sudo chronyc -N authdata
```

Ha az NTS működik, a *Mode* oszlopban `NTS` szerepel, a *KeyID* értéke pedig nullánál nagyobb.

### 3.4 Saját időszerverek hozzáadása

Hozz létre egy új forrásfájlt:

```
$ sudo nano /etc/chrony/sources.d/custom.sources
```

Belső szerver (NTS nélkül) esetén:

```
server ntp.pelda.local iburst prefer
```

Nyilvános szerver vagy NTS-t támogató szerver esetén:

```
server time.cloudflare.com iburst nts
pool pool.ntp.org iburst maxsources 4
```

Az opciók jelentése:

- `iburst` – gyorsabb szinkronizáció induláskor
- `prefer` – ezt a forrást részesíti előnyben
- `nts` – NTS-titkosítás bekapcsolása (csak támogató szervernél)

Mentés után töltsd újra a forrásokat, majd ellenőrizd őket:

```
$ sudo chronyc reload sources
$ chronyc sources
```

> **Megjegyzés:** ha teljesen le szeretnéd cserélni az Ubuntu alapértelmezett szervereit, átnevezheted vagy eltávolíthatod az `ubuntu-ntp-pools.sources` fájlt. Tartalékként viszont érdemes meghagyni.

---

## 4. Alternatíva: systemd-timesyncd

Ha minimális megoldásra van szükséged, és nincs szükséged NTS-re, használhatod a systemd-timesyncd-t. Alapból nincs telepítve Ubuntu 26.04-ben.

**Telepítés** (ez automatikusan letiltja a Chronyt):

```
$ sudo apt update
$ sudo apt install systemd-timesyncd
```

**Konfiguráció** a `/etc/systemd/timesyncd.conf` fájlban, a `[Time]` szakaszban:

```
[Time]
NTP=ntp.pelda.local time.google.com
FallbackNTP=pool.ntp.org
```

Újraindítás és ellenőrzés:

```
$ sudo systemctl restart systemd-timesyncd
$ timedatectl timesync-status
```

> **Tipp:** ha később visszatérnél a Chronyhoz, telepítsd a `chrony` csomagot; ekkor a timesyncd automatikusan leáll. Egyszerre mindig csak egy NTP-kliens legyen aktív.

---

## 5. Azonnali órabeállítás kézzel

Ha az óra jelentősen eltér, és nem akarsz várni a szokásos lekérdezési ciklusra, a Chronyt kényszerítheted az azonnali igazításra:

```
$ sudo chronyc makestep
200 OK
```

A parancs a már beállított időforrásokat használja.

> **Fontos:** a Chrony alapértelmezetten csak az indítás utáni első 3 frissítésnél engedi a nagy ugrásokat (`makestep 1 3` a `/etc/chrony/chrony.conf` fájlban). Ha a `makestep` nem segít, indítsd újra a szolgáltatást:
>
> ```
> $ sudo systemctl restart chrony && sudo chronyc makestep
> ```

**Régi módszer – ntpdate:** olyan rendszereken használható, ahol a Chrony nem fut. Ez azonban elavultnak számít, a modern Ubuntu-rendszerekhez a `chronyc makestep` ajánlott.

```
$ sudo apt install ntpdate
$ sudo ntpdate pool.ntp.org
```

---

## 6. Hibaelhárítás

### 6.1 NTS-kapcsolati hiba

Az NTS két portot használ: az UDP 123-at az NTP-forgalomhoz, a TCP 4460-at pedig az NTS-kulcscseréhez. Ellenőrizd, hogy a 4460-as port elérhető-e:

```
$ nc -zv 1.ntp.ubuntu.com 4460
```

Ha nem érhető el, két lehetőséged van:

1. Engedélyezd a kimenő TCP 4460 forgalmat a tűzfalon.
2. Térj át NTS nélküli szerverekre. Hozz létre egy tartalékfájlt:

```
$ sudo nano /etc/chrony/sources.d/fallback.sources
```

```
pool ntp.ubuntu.com iburst
pool pool.ntp.org iburst
```

Ezután tiltsd le az NTS-es alapfájlt, és töltsd újra a forrásokat:

```
$ sudo mv /etc/chrony/sources.d/ubuntu-ntp-pools.sources /etc/chrony/sources.d/ubuntu-ntp-pools.sources.disabled
$ sudo chronyc reload sources
```

### 6.2 Túl téves órajel

Az NTS TLS-t használ, a tanúsítvány-ellenőrzéshez pedig pontos óra kell. Ha az órád nagyon téved, az NTS elbukhat. Ilyenkor átmenetileg adj hozzá egy NTS nélküli szervert:

```
$ sudo nano /etc/chrony/sources.d/temp-fallback.sources
```

```
server pool.ntp.org iburst prefer
```

```
$ sudo chronyc reload sources
$ sudo chronyc makestep
```

Miután az óra helyes, a fájlt törölheted.

### 6.3 A szolgáltatás állapota és naplója

```
$ systemctl status chrony
$ journalctl -u chrony --since "1 hour ago"
```

---

## 7. Gyakori kérdések

**Mi az az NTS, és miért van alapból bekapcsolva?**
Az NTS az NTP biztonsági kiterjesztése, amely titkosítja és hitelesíti az időforgalmat. Így nem lehet közbeékelődve manipulálni a rendszeridőt. Ez fontos a TLS-tanúsítványok, a Kerberos és a naplóbejegyzések szempontjából.

**Használhatok saját belső időszervert az Ubuntu NTS-szerverei helyett?**
Igen. Hozz létre egy fájlt a `/etc/chrony/sources.d/` mappában a szerver címével, majd futtasd a `sudo chronyc reload sources` parancsot. A belső szerverek általában nem támogatják az NTS-t, ezért ne tedd rájuk az `nts` opciót. Az alapértelmezett szervereket tartalékként megtarthatod.

**Miért nincs már alapból telepítve a systemd-timesyncd?**
A 25.10-es verziótól kezdve az Ubuntu a Chronyt használja, mert az gyorsabb szinkronizációt, NTS-támogatást és időszolgáltatási képességet is kínál más gépek számára. A timesyncd továbbra is telepíthető minimalista rendszerekhez.

**A hálózatom blokkolja a 4460-as portot. Használhatok így NTP-t?**
Igen. A 4460-as port csak az NTS-kulcscseréhez kell. Ha blokkolva van, térj át NTS nélküli szerverekre a 6.1 pont szerint.

**Hogyan kényszeríthetem azonnal a szinkronizációt?**
Futtasd a `sudo chronyc makestep` parancsot. Ez a Chrony futása közben, a beállított forrásokat használva igazítja az órát.
