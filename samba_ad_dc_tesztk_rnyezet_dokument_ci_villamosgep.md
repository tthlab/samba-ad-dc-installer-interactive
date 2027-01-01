# Samba AD DC tesztkörnyezet: `VillamosGep` (100 fős villanyszerelői és gépépítő szervezet)

| Metaadat | Érték |
| :--- | :--- |
| **Dokumentum típusa** | Üzemeltetési runbook és hibakeresési napló |
| **Célkörnyezet** | Samba Active Directory Domain Controller (`serv.lan`, `DC=serv,DC=lan`) |
| **Tesztelt DC / OS** | Rocky Linux (`samba-tool` alapú AD DC) |
| **Szkript státusz** | `v2` — idempotens, UTF-8/ASCII transzliterált, `SIGPIPE`-biztos |
| **Kimeneti fájl** | `/root/samba_villamosgep_100_users.csv` (`0600`) |

---

## 1. Áttekintés és cél

Ez a dokumentum egy **100 fős villanyszerelői / villamosipari gép- és berendezésszerelő vállalat** teljes Active Directory tesztstruktúráját írja le és automatizálja `samba-tool` parancsokkal:

* **OU-hierarchia** a `VillamosGep` gyökér alatt (vezetés/iroda, műhely/gépépítés, helyszíni szerelés, IT üzemeltetés, szolgáltatási fiókok).
* **Biztonsági csoportok** (`GG_VG_*`) OU-nkénti elhelyezéssel és közös `GG_VG_Mindenki` tagsággal.
* **100 tesztfelhasználó** magyar nevekkel, `kereszt.vezetek` `sAMAccountName` képzéssel, UPN-nel (ahol a Samba verzió támogatja) és komplexitásnak megfelelő tesztjelszóval.
* **Dokumentált post-mortem** a Rocky Linux / Samba AD DC tesztelés során előjött hibákról és végleges javításaikról.

---

## 2. Előfeltételek

1. **Root jogosultság** a Samba AD DC gazdagépen.
2. **Működő AD DC** (`samba-tool ou`, `group`, `user` parancsok elérhetősége).
3. **`iconv` elérhetősége** (UTF-8 → ASCII transzliterációhoz):
   ```bash
   dnf install -y glibc-common
   ```
4. **Helyes domain-paraméterek** a szkript elején (`REALM_DOMAIN`, `BASE_DN`, `UPN_SUFFIX`).

---

## 3. Szervezeti egységek (OU), csoportok és létszámeloszlás

Gyökér DN: `OU=VillamosGep,DC=serv,DC=lan`

| Fő részleg (OU) | Al-OU | Biztonsági csoport | Létszám | Feladatkör |
| :--- | :--- | :--- | :---: | :--- |
| **Vezetes_Iroda** (10) | `Ugyletvezetes` | `GG_VG_Vezetes` | 2 | Ügyvezetés, műszaki igazgatás |
| | `Penugy_HR` | `GG_VG_Penugy_HR` | 3 | Pénzügy, kontrolling, HR |
| | `Beszerzes_Raktar` | `GG_VG_Raktar` | 2 | Beszerzés, anyaggazdálkodás |
| | `Muszaki_Elokeszites` | `GG_VG_CAD_Elokeszites` | 3 | Villamos tervezés, CAD |
| **Muhely_Gepesz** (65) | `Gepszerelok` | `GG_VG_Gepszerelok` | 25 | Műhelyi gépszerelés |
| | `Kapcsoszekreny_Epitok` | `GG_VG_Szekrenyepito` | 20 | Kapcsolószekrény-építés |
| | `Kabelezes_Szereles` | `GG_VG_Kabelezes` | 12 | Kábelezés, szerelés |
| | `Minosegbiztositas_Meres` | `GG_VG_EOV_Meres` | 8 | EOV / érintésvédelmi mérés |
| **Helyszini_Szereles** (20) | `PLC_Automatizalas` | `GG_VG_PLC` | 6 | PLC / SCADA automatizálás |
| | `Helyszini_Villanyszerelok` | `GG_VG_Helyszini` | 14 | Helyszíni villanyszerelés |
| **IT_Uzemeltetes** (5) | `Rendszergazdak` | `GG_VG_IT_Admin` | 2 | Linux / Samba rendszergazdák |
| | `Helpdesk` | `GG_VG_Helpdesk` | 3 | Helpdesk technikusok |
| **Szolgaltatasi_Fiokok** | — | — | 0 | Későbbi service accountok helye |

* **Közös tagság:** minden felhasználó bekerül a `GG_VG_Mindenki` csoportba.
* **Jelszóminta:** `VillGep<001-100>2027!` (kizárólag labor/teszt célra; élesben véletlenszerű titkosítást és azonnali jelszócsere-kényszert használj).

---

## 4. Post-mortem: feltárt hibák és végleges javítások

| # | Tünet / Hibaüzenet | Gyökérok | Megoldás a `v2` szkriptben |
| :---: | :--- | :--- | :--- |
| 1 | `Cannot add CN=...,DC=serv,DC=lan,DC=serv,DC=lan, parent does not exist!` | A `--groupou` és `--userou` a domain gyökeréhez képest **relatív** OU-utat vár, nem teljes DN-t. | `rel_ou_of()` levágja a `,${BASE_DN}` utótagot. |
| 2 | `Entry OU=VillamosGep,... already exists` | A `samba-tool ou list` relatív OU-nevet ad vissza, így a teljes DN-re kereső `grep` nem találta meg. | `ou_exists()` a relatív OU-nevet hasonlítja össze. |
| 3 | `samba-tool user create: error: no such option: --upn` | A `user create` nem fogadja el a `--upn` kapcsolót. | Külön `samba-tool user setprincipalname` lépés, `HAS_SET_UPN` képességdetektálással. |
| 4 | `Kovács` → `kovuucs`, `Gábor` → `guubor` | A `tr` bájt alapon dolgozik, ezért széttöri a 2 bájtos UTF-8 karaktereket. | `iconv -f UTF-8 -t ASCII//TRANSLIT` futtatása a `tr` előtt. |
| 5 | Csendes megállás a `user_exists` hívásnál | `set -euo pipefail` mellett a `samba-tool ... \| grep -q` találatkor `SIGPIPE` (141) hibát dobhat. | Listák egyszeri beolvasása változóba és `<<< "$out"` alapú `grep`. |
| 6 | `99` tag a `GG_VG_Mindenki` csoportban `100` helyett | Korábbi, félbeszakadt futásból maradt `gabor.kovacs` fiók csoporttagság nélkül. | Idempotens ellenőrzés + szükség esetén kézi `group addmembers` pótlás. |

---

## 5. Végleges import szkript (`/root/ou.sh`, v2)

```bash
#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Samba AD DC teszt-OU, csoport és 100 fős felhasználó-generáló szkript (v2)
# Profil: Közepes villanyszerelői / gépépítő vállalat (100 fő)
# ==============================================================================

REALM_DOMAIN="serv.lan"
BASE_DN="DC=serv,DC=lan"
UPN_SUFFIX="serv.lan"
ROOT_OU_NAME="VillamosGep"
ROOT_OU_DN="OU=${ROOT_OU_NAME},${BASE_DN}"

PASS_PREFIX="VillGep"
PASS_SUFFIX="2027!"
CREDENTIALS_FILE="/root/samba_villamosgep_100_users.csv"

if [[ "$(id -u)" -ne 0 ]]; then
  echo "Hiba: root jogosultsággal futtasd." >&2
  exit 1
fi

command -v samba-tool >/dev/null 2>&1 || {
  echo "Hiba: samba-tool nem található." >&2
  exit 1
}

command -v iconv >/dev/null 2>&1 || {
  echo "Hiba: iconv nem található (telepítsd: dnf install glibc-common)." >&2
  exit 1
}

HAS_SET_UPN=0
if samba-tool user --help 2>&1 | grep -qw "setprincipalname"; then
  HAS_SET_UPN=1
fi

EXISTING_OUS="$(samba-tool ou list 2>/dev/null || true)"
EXISTING_GROUPS="$(samba-tool group list 2>/dev/null || true)"
EXISTING_USERS="$(samba-tool user list 2>/dev/null || true)"

rel_ou_of() {
  printf '%s' "${1%,${BASE_DN}}"
}

ou_exists() {
  local rel_ou
  rel_ou="$(rel_ou_of "$1")"
  grep -xF "$rel_ou" <<< "$EXISTING_OUS" >/dev/null 2>&1
}

ensure_ou() {
  local parent_dn="$1"
  local name="$2"
  local full_dn="OU=${name},${parent_dn}"
  if ! ou_exists "$full_dn"; then
    samba-tool ou add "$full_dn" >/dev/null
    EXISTING_OUS+=$'\n'"$(rel_ou_of "$full_dn")"
    echo "[OU+] $full_dn"
  fi
}

group_exists() {
  local group_name="$1"
  grep -xF "$group_name" <<< "$EXISTING_GROUPS" >/dev/null 2>&1
}

ensure_group() {
  local group_name="$1"
  local ou_dn="$2"
  local desc="$3"
  local rel_ou
  rel_ou="$(rel_ou_of "$ou_dn")"

  if ! group_exists "$group_name"; then
    samba-tool group add "$group_name" --groupou="$rel_ou" --description="$desc" >/dev/null
    EXISTING_GROUPS+=$'\n'"$group_name"
    echo "[GRP+] $group_name ($rel_ou)"
  fi
}

user_exists() {
  local sam="$1"
  grep -xF "$sam" <<< "$EXISTING_USERS" >/dev/null 2>&1
}

translit_hu() {
  printf '%s' "$1" \
    | iconv -f UTF-8 -t ASCII//TRANSLIT \
    | tr '[:upper:]' '[:lower:]' \
    | tr -cd 'a-z0-9._-'
}

# 1. OU struktúra létrehozása
echo "=== OU struktúra létrehozása ==="
ensure_ou "$BASE_DN" "$ROOT_OU_NAME"

ensure_ou "$ROOT_OU_DN" "Vezetes_Iroda"
ensure_ou "$ROOT_OU_DN" "Muhely_Gepesz"
ensure_ou "$ROOT_OU_DN" "Helyszini_Szereles"
ensure_ou "$ROOT_OU_DN" "IT_Uzemeltetes"
ensure_ou "$ROOT_OU_DN" "Szolgaltatasi_Fiokok"

ensure_ou "OU=Vezetes_Iroda,${ROOT_OU_DN}" "Ugyletvezetes"
ensure_ou "OU=Vezetes_Iroda,${ROOT_OU_DN}" "Penugy_HR"
ensure_ou "OU=Vezetes_Iroda,${ROOT_OU_DN}" "Beszerzes_Raktar"
ensure_ou "OU=Vezetes_Iroda,${ROOT_OU_DN}" "Muszaki_Elokeszites"

ensure_ou "OU=Muhely_Gepesz,${ROOT_OU_DN}" "Gepszerelok"
ensure_ou "OU=Muhely_Gepesz,${ROOT_OU_DN}" "Kapcsoszekreny_Epitok"
ensure_ou "OU=Muhely_Gepesz,${ROOT_OU_DN}" "Kabelezes_Szereles"
ensure_ou "OU=Muhely_Gepesz,${ROOT_OU_DN}" "Minosegbiztositas_Meres"

ensure_ou "OU=Helyszini_Szereles,${ROOT_OU_DN}" "PLC_Automatizalas"
ensure_ou "OU=Helyszini_Szereles,${ROOT_OU_DN}" "Helyszini_Villanyszerelok"

ensure_ou "OU=IT_Uzemeltetes,${ROOT_OU_DN}" "Rendszergazdak"
ensure_ou "OU=IT_Uzemeltetes,${ROOT_OU_DN}" "Helpdesk"

# 2. Csoportok létrehozása
echo "=== Csoportok létrehozása ==="
ensure_group "GG_VG_Mindenki" "$ROOT_OU_DN" "VillamosGep osszes munkatars"
ensure_group "GG_VG_Vezetes" "OU=Ugyletvezetes,OU=Vezetes_Iroda,${ROOT_OU_DN}" "Ugyletvezetes"
ensure_group "GG_VG_Penugy_HR" "OU=Penugy_HR,OU=Vezetes_Iroda,${ROOT_OU_DN}" "Penugy es HR"
ensure_group "GG_VG_Raktar" "OU=Beszerzes_Raktar,OU=Vezetes_Iroda,${ROOT_OU_DN}" "Beszerzes es raktar"
ensure_group "GG_VG_CAD_Elokeszites" "OU=Muszaki_Elokeszites,OU=Vezetes_Iroda,${ROOT_OU_DN}" "Muszaki elokeszites es rajz"
ensure_group "GG_VG_Gepszerelok" "OU=Gepszerelok,OU=Muhely_Gepesz,${ROOT_OU_DN}" "Muhelyi gepszerelok"
ensure_group "GG_VG_Szekrenyepito" "OU=Kapcsoszekreny_Epitok,OU=Muhely_Gepesz,${ROOT_OU_DN}" "Kapcsoszekreny epitok"
ensure_group "GG_VG_Kabelezes" "OU=Kabelezes_Szereles,OU=Muhely_Gepesz,${ROOT_OU_DN}" "Kabelezes es szereles"
ensure_group "GG_VG_EOV_Meres" "OU=Minosegbiztositas_Meres,OU=Muhely_Gepesz,${ROOT_OU_DN}" "EOV es merestechnika"
ensure_group "GG_VG_PLC" "OU=PLC_Automatizalas,OU=Helyszini_Szereles,${ROOT_OU_DN}" "PLC es automatizalas"
ensure_group "GG_VG_Helyszini" "OU=Helyszini_Villanyszerelok,OU=Helyszini_Szereles,${ROOT_OU_DN}" "Helyszini villanyszerelok"
ensure_group "GG_VG_IT_Admin" "OU=Rendszergazdak,OU=IT_Uzemeltetes,${ROOT_OU_DN}" "IT rendszergazdak"
ensure_group "GG_VG_Helpdesk" "OU=Helpdesk,OU=IT_Uzemeltetes,${ROOT_OU_DN}" "IT helpdesk"

# 3. 100 fős névbank
declare -a NAMES=(
  "Kovács|Gábor" "Nagy|Péter" "Szabó|László" "Tóth|Zoltán" "Varga|Tamás"
  "Horváth|István" "Kiss|Attila" "Molnár|Balázs" "Németh|József" "Farkas|Sándor"
  "Balogh|Krisztián" "Papp|Dávid" "Takács|Ferenc" "Juhász|Róbert" "Lakatos|Viktor"
  "Mészáros|Norbert" "Oláh|Imre" "Simon|Zsolt" "Rácz|Ádám" "Fekete|Bence"
  "Szilágyi|Márk" "Török|Csaba" "Fehér|György" "Király|Tibor" "Bognár|Richárd"
  "Szűcs|Roland" "Pintér|Miklós" "Gál|Károly" "Kovács|Erika" "Nagy|Mónika"
  "Szabó|Andrea" "Tóth|Katalin" "Varga|Zsuzsanna" "Horváth|Éva" "Kiss|Ilona"
  "Molnár|Anita" "Németh|Bernadett" "Farkas|Judit" "Balogh|Réka" "Papp|Nóra"
  "Takács|Dóra" "Juhász|Gabriella" "Lakatos|Tímea" "Mészáros|Edina" "Oláh|Melinda"
  "Simon|Kinga" "Rácz|Brigitta" "Fekete|Zsófia" "Szilágyi|Veronika" "Török|Eszter"
  "Fehér|Péter" "Király|Gábor" "Bognár|László" "Szűcs|Zoltán" "Pintér|Tamás"
  "Gál|István" "Hegedűs|Attila" "Jónás|Balázs" "Katona|József" "Lengyel|Sándor"
  "Márton|Krisztián" "Nádor|Dávid" "Orbán|Ferenc" "Palotai|Róbert" "Quitt|Viktor"
  "Rózsa|Norbert" "Sárközi|Imre" "Tamás|Zsolt" "Uj|Ádám" "Vass|Bence"
  "Wéber|Márk" "Zsoldos|Csaba" "Ács|György" "Barta|Tibor" "Csonka|Richárd"
  "Deák|Roland" "Erős|Miklós" "Fábián|Károly" "Gulyás|Péter" "Hajdú|Gábor"
  "Illés|László" "Jakab|Zoltán" "Keleti|Tamás" "Lázár|István" "Major|Attila"
  "Nyúl|Balázs" "Orosz|József" "Pataki|Sándor" "Révész|Krisztián" "Sipos|Dávid"
  "Tárnok|Ferenc" "Váradi|Róbert" "Zámori|Viktor" "Bálint|Norbert" "Czinege|Imre"
  "Dömötör|Zsolt" "Egedi|Ádám" "Fodor|Bence" "Gonda|Márk" "Huszár|Csaba"
)

install -m 0600 /dev/null "$CREDENTIALS_FILE"
echo "idx;samAccountName;upn;displayName;department;title;ou_dn;group_name;password" >> "$CREDENTIALS_FILE"

create_dept_users() {
  local start_idx="$1"
  local count="$2"
  local dept="$3"
  local title="$4"
  local ou_dn="$5"
  local group_name="$6"
  local rel_ou
  rel_ou="$(rel_ou_of "$ou_dn")"

  local i idx raw_name last_name first_name clean_last clean_first sam upn display_name password

  for ((i = 0; i < count; i++)); do
    idx=$((start_idx + i))
    raw_name="${NAMES[$idx]}"
    last_name="${raw_name%%|*}"
    first_name="${raw_name##*|}"

    clean_last="$(translit_hu "$last_name")"
    clean_first="$(translit_hu "$first_name")"
    sam="$(printf '%s.%s' "$clean_first" "$clean_last" | cut -c1-20)"
    upn="${sam}@${UPN_SUFFIX}"
    display_name="${last_name} ${first_name}"
    password="${PASS_PREFIX}$(printf '%03d' "$((idx + 1))")${PASS_SUFFIX}"

    if user_exists "$sam"; then
      echo "[SKIP] $sam már létezik"
      echo "${idx};${sam};${upn};${display_name};${dept};${title};${ou_dn};${group_name};${password}" >> "$CREDENTIALS_FILE"
      continue
    fi

    samba-tool user create "$sam" "$password" \
      --userou="$rel_ou" \
      --given-name="$first_name" \
      --surname="$last_name" \
      --initials="$(printf '%s' "$first_name" | cut -c1)" \
      --job-title="$title" \
      --department="$dept" \
      --mail-address="${sam}@${REALM_DOMAIN}" >/dev/null

    if [[ "$HAS_SET_UPN" -eq 1 ]]; then
      samba-tool user setprincipalname "$sam" "$upn" >/dev/null
    fi

    samba-tool group addmembers "$group_name" "$sam" >/dev/null
    samba-tool group addmembers "GG_VG_Mindenki" "$sam" >/dev/null

    EXISTING_USERS+=$'\n'"$sam"
    echo "[USR+] $sam -> $group_name"
    echo "${idx};${sam};${upn};${display_name};${dept};${title};${ou_dn};${group_name};${password}" >> "$CREDENTIALS_FILE"
  done
}

echo "=== 100 felhasználó létrehozása ==="
if [[ "$HAS_SET_UPN" -eq 0 ]]; then
  echo "[INFO] A setprincipalname nem támogatott ebben a Samba verzióban, az UPN lépés kimarad."
fi

create_dept_users  0  2 "Ügyvezetés"        "Ügyvezető / Műszaki ig."     "OU=Ugyletvezetes,OU=Vezetes_Iroda,${ROOT_OU_DN}"     "GG_VG_Vezetes"
create_dept_users  2  3 "Pénzügy és HR"     "Kontroller / HR munkatárs"    "OU=Penugy_HR,OU=Vezetes_Iroda,${ROOT_OU_DN}"        "GG_VG_Penugy_HR"
create_dept_users  5  2 "Beszerzés/Raktár"  "Anyaggazdálkodó"             "OU=Beszerzes_Raktar,OU=Vezetes_Iroda,${ROOT_OU_DN}"  "GG_VG_Raktar"
create_dept_users  7  3 "Műszaki előkész."  "Villamos tervező / CAD"       "OU=Muszaki_Elokeszites,OU=Vezetes_Iroda,${ROOT_OU_DN}" "GG_VG_CAD_Elokeszites"
create_dept_users 10 25 "Gépszerelés"       "Villamos gépész"              "OU=Gepszerelok,OU=Muhely_Gepesz,${ROOT_OU_DN}"       "GG_VG_Gepszerelok"
create_dept_users 35 20 "Kapcsolószekrény"  "Kapcsolószekrény-építő"      "OU=Kapcsoszekreny_Epitok,OU=Muhely_Gepesz,${ROOT_OU_DN}" "GG_VG_Szekrenyepito"
create_dept_users 55 12 "Kábelezés"         "Kábelező / szerelő"           "OU=Kabelezes_Szereles,OU=Muhely_Gepesz,${ROOT_OU_DN}"  "GG_VG_Kabelezes"
create_dept_users 67  8 "Minőségbizt."      "EOV / érintésvédelmi mérő"   "OU=Minosegbiztositas_Meres,OU=Muhely_Gepesz,${ROOT_OU_DN}" "GG_VG_EOV_Meres"
create_dept_users 75  6 "PLC/Automatizálás" "PLC / SCADA mérnök"           "OU=PLC_Automatizalas,OU=Helyszini_Szereles,${ROOT_OU_DN}" "GG_VG_PLC"
create_dept_users 81 14 "Helyszíni szer."   "Helyszíni villanyszerelő"     "OU=Helyszini_Villanyszerelok,OU=Helyszini_Szereles,${ROOT_OU_DN}" "GG_VG_Helyszini"
create_dept_users 95  2 "IT üzemeltetés"   "Linux/Samba rendszergazda"    "OU=Rendszergazdak,OU=IT_Uzemeltetes,${ROOT_OU_DN}"  "GG_VG_IT_Admin"
create_dept_users 97  3 "IT üzemeltetés"   "Helpdesk technikus"            "OU=Helpdesk,OU=IT_Uzemeltetes,${ROOT_OU_DN}"         "GG_VG_Helpdesk"

echo "Kész! 100 felhasználó feldolgozva."
echo "Jelszólista: $CREDENTIALS_FILE"
```

---

## 6. Telepítés, futtatás és validálás

```bash
chmod +x /root/ou.sh
bash /root/ou.sh 2>&1 | tee /root/samba_villamosgep_import.log

# OU-k ellenőrzése
samba-tool ou list | grep VillamosGep

# Csoporttagok száma (100 a cél; korábbi részleges futás után pótolható a hiányzó tag)
samba-tool group listmembers GG_VG_Mindenki | wc -l

# CSV sorok (1 fejléc + 100 felhasználó = 101)
wc -l /root/samba_villamosgep_100_users.csv
```

---

## 7. Rollback / takarítás (tesztkörnyezet eltávolítása)

```bash
# Felhasználók eltávolítása a CSV alapján
awk -F';' 'NR>1 {print $2}' /root/samba_villamosgep_100_users.csv | while read -r sam; do
  samba-tool user delete "$sam" 2>/dev/null || true
done

# Csoportok eltávolítása
for grp in GG_VG_Mindenki GG_VG_Vezetes GG_VG_Penugy_HR GG_VG_Raktar GG_VG_CAD_Elokeszites \
           GG_VG_Gepszerelok GG_VG_Szekrenyepito GG_VG_Kabelezes GG_VG_EOV_Meres \
           GG_VG_PLC GG_VG_Helyszini GG_VG_IT_Admin GG_VG_Helpdesk; do
  samba-tool group delete "$grp" 2>/dev/null || true
done

# OU-k listázása (legmélyebb szinttől visszafelé eltávolítandó)
samba-tool ou list | grep -E '^OU=' | tac
```