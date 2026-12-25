# SDDM beállítás Kubuntu-n

A bejelentkező képernyő ne mutasson felhasználókat, a belépés kézi névbeírással és jelszóval történjen.

**Környezet:** Kubuntu (KDE Plasma), SDDM bejelentkező, Breeze téma.

## Kiinduló állapot

- Az SDDM a `/usr/lib/sddm/sddm.conf.d/` (ha van) és a `/etc/sddm.conf` fájlokat olvassa először, utána az `/etc/sddm.conf.d/` mappa fájljait. Ami később olvasódik, az felülírja a korábbit.
- Az alapértelmezett fájlokhoz nem kell hozzányúlni. A saját beállítást az `/etc/sddm.conf.d/` mappába tesszük.
- Ellenőrizd, van-e már ott valami:

```bash
ls /etc/sddm.conf.d/ /usr/lib/sddm/sddm.conf.d/ 2>/dev/null
ls /etc/sddm.conf 2>/dev/null
```

## Lépések

### 1. Nézd meg, mi van beállítva

```bash
grep -rn "Uid\|HideUsers\|RememberLastUser\|\[Users\]" /etc/sddm.conf /etc/sddm.conf.d/ /usr/lib/sddm/sddm.conf.d/ 2>/dev/null
```

### 2. Hozd létre a saját fájlt

```bash
sudo mkdir -p /etc/sddm.conf.d
sudo tee /etc/sddm.conf.d/zz-hide-users.conf << 'EOF'
[Users]
RememberLastUser=false
MinimumUid=60000
MaximumUid=60001
HideUsers=felhasznalonev
EOF
```

- A `HideUsers` sorba a saját felhasználóneved írd. Kis- és nagybetűre érzékeny.
- A `60000–60001` tartományban nincs felhasználó, ezért a lista üres lesz.
- A `zz-` előtag miatt ez a fájl utoljára töltődik be, így felülírja a többit.

### 3. Töröld a megjegyzett utolsó felhasználót

Az SDDM a legutóbbi belépő nevét a `state.conf` fájlban tárolja. A `RememberLastUser=false` csak az újabb mentést tiltja le, a régi bejegyzést egyszer ki kell törölni.

```bash
sudo grep -n "User" /var/lib/sddm/state.conf
sudo sed -i '/^User=/d' /var/lib/sddm/state.conf
```

### 4. Indítsd újra az SDDM-et

```bash
sudo systemctl restart sddm
```

> **Figyelem:** ez kilépteti a futó munkamenetet. Előbb ments el mindent, vagy indítsd újra a gépet.

## Eredmény

Nincs felhasználólista, a Felhasználónév és a Jelszó mező üres. A nevet kézzel kell beírni. A következő belépés után sem kerül vissza a név a `state.conf` fájlba.

## Hibakeresés

| Tünet | Ok | Teendő |
|---|---|---|
| A lista eltűnt, de a mezőben ott a név | A `state.conf` `User=` sora | 3. lépés |
| A lista változatlan | Másik fájl felülírja a beállítást | 1. lépés `grep` parancsa; a `zz-` fájlnak kell utoljára töltődnie. Ha van `/etc/sddm.conf`, ellenőrizd, nem tartalmaz-e `[Users]` szakaszt |
| A `nano` után nem jött létre a fájl | Mentés nélkül zártad be | Használd a `tee` parancsot, vagy `nano`-ban: Ctrl+O, Enter, Ctrl+X |
| A `sudo` nem ír az `/etc` alá | Nincs jogosultság | Ellenőrizd, hogy a felhasználó sudo-csoportban van-e |

## Visszaállítás

```bash
sudo rm /etc/sddm.conf.d/zz-hide-users.conf
sudo systemctl restart sddm
```

> **Megjegyzés:** A felhasználónév elrejtése csak kozmetikai védelem. A valódi védelem az erős jelszó és a lemeztitkosítás (LUKS), főleg hordozható gépen.
