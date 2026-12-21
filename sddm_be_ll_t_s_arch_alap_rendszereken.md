# SDDM beállítás Arch / Manjaro / CachyOS / BigLinux rendszereken

**Arch · Manjaro · CachyOS · BigLinux · KDE Plasma · SDDM**

A bejelentkező képernyő ne mutasson felhasználókat, a belépés kézi névbeírással és jelszóval történjen.

## Kiinduló állapot (Arch-alapú rendszerek sajátosságai)

* **Konfigurációs sorrend:** Az SDDM először a `/usr/lib/sddm/sddm.conf.d/default.conf` alapfájlt olvassa be, majd ábécésorrendben az `/etc/sddm.conf.d/` mappában lévő fájlokat, végül a régi `/etc/sddm.conf` fájlt (ha létezik).
* **Felülírás:** A `zz-hide-users.conf` elnevezés biztosítja, hogy a mi fájlunk töltődjön be utoljára a `/etc/sddm.conf.d/` mappán belül, így felülírva a rendszer alapbeállításait (pl. a `kde_settings.conf`-ot vagy a `default.conf`-ot).
* **Téma-eltérések:** A Manjaro, CachyOS és BigLinux gyakran egyedi SDDM témát vagy előre beállított `kde_settings.conf` fájlt használ a KDE Rendszerbeállításokból, de a `[Users]` szakasz beállításai itt is ugyanúgy működnek.

## Lépések

### 1. Nézd meg, mi van beállítva

Ellenőrizd, hogy létezik-e már `kde_settings.conf`, `/etc/sddm.conf` vagy bármi más, ami a `[Users]` szakaszt módosítja:

```bash
ls -la /etc/sddm.conf.d/
grep -rn "Uid\|HideUsers\|\[Users\]" /etc/sddm.conf /etc/sddm.conf.d/ /usr/lib/sddm/sddm.conf.d/ 2>/dev/null
```

### 2. Hozd létre a saját fájlt

Hozd létre a `/etc/sddm.conf.d/zz-hide-users.conf` fájlt (ha a mappa még nem létezne, előbb futtasd a `sudo mkdir -p /etc/sddm.conf.d` parancsot):

```bash
sudo tee /etc/sddm.conf.d/zz-hide-users.conf << 'EOF'
[Users]
RememberLastUser=false
MinimumUid=60000
MaximumUid=60001
HideUsers=felhasznaloneved
EOF
```

* A `HideUsers` sorba a saját felhasználóneved írd, kis- és nagybetűre érzékeny.
* A `60000–60001` tartományban normál esetben nincs felhasználó, ezért a lista üres lesz.
* Ha több felhasználó van a gépen, és mindegyiket el akarod rejteni, vesszővel elválasztva sorold fel őket a `HideUsers` sorban.

### 3. Töröld a megjegyzett utolsó felhasználót

Az SDDM a legutóbbi belépő nevét a `/var/lib/sddm/state.conf` fájlban tárolja, és a bejelentkező téma ezt tölti be a mezőbe. A `RememberLastUser=false` csak az újabb mentést tiltja le, a régi bejegyzést egyszer ki kell törölni.

```bash
sudo grep -n "User" /var/lib/sddm/state.conf
sudo sed -i '/^User=/d' /var/lib/sddm/state.conf
```

### 4. Indítsd újra az SDDM-et

```bash
sudo systemctl restart sddm
```

> **Figyelem:** Ez a parancs azonnal kilépteti a futó grafikus munkamenetet. Előbb ments el mindent, vagy egyszerűen indítsd újra a gépet.

## Eredmény

Nincs felhasználólista, a Felhasználónév és a Jelszó mező üres. A nevet kézzel kell beírni. A következő belépés után sem kerül vissza a név a `state.conf`-ba.

## Hibakeresés

| Tünet | Ok | Teendő |
| :--- | :--- | :--- |
| A lista eltűnt, de a mezőben ott a név | A `state.conf` `User=` sora | 3. lépés |
| A lista változatlan | A `/etc/sddm.conf` (régi formátum) vagy más fájl felülírja az értékeket | 1. lépés `grep`. Ha van `/etc/sddm.conf`, ellenőrizd, mert az felülírhatja a `.d/` mappát |
| A téma továbbra is mutatja az ikont/mezőt | Egyes Manjaro/CachyOS/BigLinux témák figyelmen kívül hagyják az üres listát | KDE Rendszerbeállítások → Színek és témák → Bejelentkező képernyő (SDDM): válts át a **Breeze** témára |
| A `nano` után nem jött létre fájl | Mentés nélkül zártad be | Használd a `tee` parancsot, vagy a `nano`-ban `Ctrl+O`, `Enter`, `Ctrl+X` |

## Visszaállítás

```bash
sudo rm /etc/sddm.conf.d/zz-hide-users.conf
sudo systemctl restart sddm
```

> **Megjegyzés:** A felhasználónév elrejtése csak kozmetikai védelem. A valódi védelem az erős jelszó és a lemeztitkosítás (LUKS), főleg hordozható gépen.