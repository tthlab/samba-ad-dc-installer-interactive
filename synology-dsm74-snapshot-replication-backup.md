# Synology DSM 7.4 Mentési és Pillanatfelvétel-kezelési (Snapshot Replication + Hyper Backup) Útmutató

Ez a dokumentum a **Synology DSM 7.4** alapú, **Synology Directory Server** (Active Directory) és **Btrfs** fájlszerver (`homes`, `kozos`, `penzugy`) környezethez készült, reprodukálható adatvédelmi útmutató.

A rendszer teljes körű védelméhez **két pillérre** van szükség:
1. **Snapshot Replication (Btrfs pillanatfelvételek + replikáció):** Villámgyors (másodpercek alatti) visszaállítás véletlen fájltörlés, felülírás vagy zsarolóvírus (ransomware) támadás ellen a megosztott mappákban (`homes`, `kozos`, `penzugy`) [1.2.2, 1.2.6].
2. **Hyper Backup (Alkalmazás- és rendszermentés):** A **Synology Directory Server** (AD adatbázis, felhasználók, csoportok, GPO-k), a **DNS Server** és a **DSM rendszerkonfiguráció** mentése, amelyeket a pillanatfelvételek önmagukban nem védenek [1.3.2, 1.3.12].

---

## 1. LÉPÉS: Előfeltételek és DSM 7.4 optimalizálás

### 1.1. Btrfs fájlrendszer és szabad hely ellenőrzése
1. Nyisd meg a **Tároláskezelőt (Storage Manager) > Tárolás** menüpontot.
2. Ellenőrizd, hogy a megosztott mappákat tároló kötet **Btrfs** fájlrendszerű, és rendelkezik legalább néhány gigabájt szabad hellyel (a Snapshot Replication minimum 100 MB szabad helyet követel meg megosztott mappánként, de a pillanatfelvételek növekedése miatt érdemes a kötet legalább 15–20%-át szabadon hagyni) [1.2.2, 1.2.4].

### 1.2. DSM 7.4 Deduplikáció és tömörítés összehangolása (Fontos!)
Ha a DSM 7.4-ben használod a HDD-alapú **utófeldolgozási deduplikációt vagy tömörítést**, a hivatalos Synology ajánlás szerint **először futtasd le a deduplikációs/tömörítési feladatot**, és csak utána készítsd el az első pillanatfelvételeket és replikációs feladatokat [1.2.3]. Így a pillanatfelvételek már a csökkentett méretű adatblokkokra hivatkoznak, és nem foglalnak felesleges tárhelyet [1.2.3].

### 1.3. Fájl-hozzáférési idő (atime) rögzítésének csökkentése
A pillanatfelvételek tárhelyigényének minimalizálása érdekében (hogy egy fájl puszta megnyitása ne okozzon metaadat-módosítást és ne növelje a pillanatfelvétel méretét):
1. Nyisd meg: **Vezérlőpult > Megosztott mappa**.
2. Válaszd ki a mappát (pl. `homes`, `kozos`), kattints a **Szerkesztés > Speciális** fülre.
3. A **Fájl-hozzáférési idő rögzítése** opciót állítsd **Soha** (vagy *Naponta*) értékre [1.2.1].

---

## 2. LÉPÉS: Helyi pillanatfelvételek (Snapshot Replication) beállítása

### 2.1. Csomag telepítése
1. Nyisd meg a **Csomagkezelőt (Package Center)**, keresd meg a **Snapshot Replication** csomagot, és telepítsd [1.2.7].

### 2.2. Ütemezett pillanatfelvételek beállítása (`homes`, `kozos`, `penzugy`)
1. Indítsd el a **Snapshot Replication** alkalmazást, és a bal oldali menüben válaszd a **Pillanatfelvételek (Snapshots)** pontot [1.2.8].
2. Jelöld ki a **`homes`** megosztott mappát, majd kattints a **Beállítások** gombra [1.2.8]:
   * **Ütemezés fül:**
     * Pipáld be a **Pillanatfelvétel-ütemezés engedélyezése** opciót [1.2.8].
     * **Napok:** *Hétfőtől péntekig* (vagy *Minden nap*, ha hétvégén is van munkavégzés) [1.2.8].
     * **Gyakoriság:** *1 óránként* (például `08:00` és `18:00` között), a `kozos` és `penzugy` mappáknál akár *30 percenként* [1.2.8].
   * **Megőrzés (Retention) fül:**
     * Válaszd az **Intelligens megőrzés (Smart Retention / GFS modell)** opciót [1.2.1, 1.2.5]:
       * **Óránkénti pillanatfelvételek:** `24` (az elmúlt 1-2 munkanap óránkénti állapota) [1.2.6]
       * **Napi pillanatfelvételek:** `14` (az elmúlt 2 hét napi záró állapota)
       * **Heti pillanatfelvételek:** `8` (az elmúlt 2 hónap heti állapota)
       * **Havi pillanatfelvételek:** `6` (fél évre visszamenő havi mentés)
   * **Speciális fül:**
     * **Pillanatfelvétel láthatóvá tétele:** Kapcsold ki a `homes` és `penzugy` mappáknál (hogy a `#snapshot` rejtett könyvtár ne zavarja a Kubuntu kliensek fájlkezelőjét), de a `kozos` mappánál igény szerint bekapcsolható, így a felhasználók önállóan is vissza tudnak állítani korábbi fájlverziókat a `#snapshot` mappából [1.2.2, 1.2.8].
3. Ismételd meg ugyanezt a beállítást a **`kozos`** és **`penzugy`** megosztott mappákra is.

### 2.3. Megváltoztathatatlan (Immutable) pillanatfelvételek (Zsarolóvírus-védelem)
Amennyiben a Synology NAS modell támogatja a WORM (Write-Once-Read-Many) pillanatfelvételeket [1.2.2, 1.2.14]:
1. A **Snapshot Replication > Pillanatfelvételek** menüben hozz létre egy külön, napi ütemezésű szabályt, vagy a kézi/kritikus pillanatfelvételeknél engedélyezd a **Megváltoztathatatlan pillanatfelvétel (Immutable Snapshot)** opciót (pl. `7` vagy `14` napos zárolási idővel) [1.2.2, 1.2.14].
2. *Hatása:* A zárolási időn belül még a `root` vagy tartományi rendszergazdai fiókkal sem törölhető a pillanatfelvétel, így egy kompromittált admin fiók esetén is garantált a tiszta visszaállítás.

### 2.4. Karbantartási ablak beállítása (Terület-visszanyerés)
A törölt pillanatfelvételek által felszabadított blokkok visszanyerése (Space Reclamation) terhelheti a lemezeket, ezért ütemezd munkaidőn kívülre [1.2.1]:
1. Nyisd meg: **Tároláskezelő > Tárolás > Globális beállítások > Terület-visszanyerés**.
2. Állíts be egy **Ütemezést**, például minden nap `01:00` és `05:00` óra közé [1.2.1].

---

## 3. LÉPÉS: Távoli replikáció beállítása másodlagos Synology NAS-ra (Opcionális)

Ha rendelkezel egy másodlagos (telephelyen belüli vagy távoli) Btrfs-képes Synology NAS-sal, a pillanatfelvételeket automatikusan átmásolhatod rá [1.2.7]:

1. **Hálózati portok:** Engedélyezd a tűzfalon a **TCP 5566** (és a menedzsmenthez a DSM HTTPS **5001**) portot a forrás és a cél NAS között [1.2.4, 1.2.7].
2. **Replikációs feladat létrehozása:**
   * Nyisd meg a **Snapshot Replication > Replikáció** menüpontot [1.2.4].
   * Kattints a **Létrehozás** gombra, válaszd a **Távoli** célt, add meg a másodlagos NAS IP-címét és rendszergazdai adatait [1.2.4, 1.2.7].
   * Kapcsold be az **Átvitel titkosítása (Encrypt transfer)** opciót [1.2.2].
   * Válaszd ki a replikálandó mappákat (`homes`, `kozos`, `penzugy`) [1.2.4].
   * **Ütemezés és eltolás:** A Synology DSM 7.4 teljesítmény-ajánlása szerint ne indítsd egyszerre az összes mappa replikációját; **csúsztasd el a kezdési időpontokat** (pl. `homes`: minden óra :05-kor, `kozos`: minden óra :20-kor, `penzugy`: minden óra :35-kor), és állítsd be az egyidejű replikációs feladatok számát a CPU-szálak számához igazítva [1.2.1].

---

## 4. LÉPÉS: Active Directory (Synology Directory Server) mentése Hyper Backuppal

> **Kritikus figyelmeztetés:** A `Snapshot Replication` **csak a megosztott mappák fájljait** menti [1.2.2]. Magát az Active Directory adatbázist (felhasználói fiókok, SID-ek, jelszavak, csoporttagságok, GPO-k) és a DNS rekordokat **kötelező a Hyper Backup segítségével menteni** [1.3.2, 1.3.12]! Ha a NAS meghibásodik, és az AD-t újonnan kell létrehoznod, a felhasználók új SID-et kapnak, és a régi fájlok jogosultságai szétesnek.

### 4.1. Hyper Backup feladat létrehozása
1. Telepítsd a **Hyper Backup** csomagot a Csomagkezelőből [1.3.10].
2. Hozz létre egy új **Adatmentési feladatot (Data backup task)**:
   * **Célhely:** Külső USB meghajtó, másodlagos Synology NAS, vagy C2 Storage / S3 felhőtárhely [1.3.10, 1.3.14]. *(Soha ne csak ugyanarra a kötetre ments, amin az éles adat van!)*
   * **Mappák kiválasztása:** Választhatsz csak alkalmazásmentést (ha a fájlokat a Snapshot Replication már védi), vagy kijelölheted a legfontosabb megosztott mappákat is a 3-2-1 mentési szabály teljesítéséhez [1.3.6, 1.3.15].
   * **Alkalmazások kiválasztása (Kötelező!):**
     * **Synology Directory Server** (automatikusan magával viszi a szükséges DNS beállításokat is) [1.3.2]
     * **DNS Server** [1.3.12]
   * **Mentési beállítások:**
     * Engedélyezd a **Rendszerkonfiguráció biztonsági mentését** (megőrzi a kvótaszabályokat, hálózati és SMB3 beállításokat).
     * Engedélyezd az **Ügyféloldali titkosítást** (jelszóval + kulcsfájl letöltésével, amit külön helyen őrizz meg!).
   * **Ütemezés és rotáció:**
     * Ütemezd naponta éjszaka (pl. `02:00`-kor), és kapcsold be a **Smart Recycle** rotációt (pl. `30` vagy `60` verzió megőrzésével).

---

## 5. LÉPÉS: Visszaállítási folyamatok (Katasztrófa-forgatókönyvek)

### A) Egyetlen fájl vagy mappa visszaállítása (pl. egy Kubuntu felhasználó törölt egy dokumentumot)
1. Nyisd meg a **Snapshot Replication > Helyreállítás (Recovery)** menüpontot [1.2.2].
2. Válaszd ki a `homes` (vagy `kozos`) mappát, majd kattints a **Pillanatfelvétel > Tallózás (Browse)** gombra [1.2.2, 1.2.7].
3. Megnyílik a File Station a kiválasztott időpont állapotával: navigálj a felhasználó mappájába (`homes/@DH-TARTOMANY/0/felhasznalo-...` vagy `homes/felhasznalo`), jobb klikk a fájlra/mappára, és válaszd a **Másolás ide...** (felülírás vagy új néven mentés) opciót.
4. *Tipp:* Ha a felhasználó **teljes** saját mappáját kell visszaállítani egy korábbi állapotra, a **Helyreállítás > Művelet > Klónozás új névvel** funkcióval csatold fel a pillanatfelvételt egy ideiglenes megosztott mappaként (pl. `homes_restore`), így nem zavarod meg a többi 19 felhasználó aktív munkamenetét [1.2.2, 1.2.7].

### B) Teljes NAS csere / összeomlás utáni helyreállítás (AD + Kvóták + Fájlok)
1. Az új/helyreállított Synology NAS-on telepítsd a **Hyper Backup** csomagot.
2. Állítsd vissza először a **Rendszerkonfigurációt**, majd a **Synology Directory Server** és **DNS Server** alkalmazásokat [1.3.2, 1.3.6].
3. Indítsd újra a NAS-t, és ellenőrizd, hogy a tartományvezérlő és a DNS elindult [1.3.4].
4. Állítsd vissza a megosztott mappákat (`homes`, `kozos`, `penzugy`) a távoli replikációs célról (**Snapshot Replication > Feladatátvétel / Failover**) vagy a Hyper Backup mentésből – mivel az AD felhasználók SID-jei megegyeznek az eredetivel, a Kubuntu 26.04 kliensek újracsatlakoztatás nélkül azonnal visszakapják a hozzáférésüket [1.2.2, 1.3.2].
