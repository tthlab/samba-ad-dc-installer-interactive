# Proxmox VM-ek izolálása külön VLAN-ra és elérése a `192.168.16.0/24` hálózatból
# Teszt
> **Rövid válasz:** Igen, abszolút lehetséges — és pontosan így érdemes gyakorolni, labort építeni vagy élesben szegmentálni. A kulcs, hogy **a VLAN (L2) és az IP-alhálózat (L3) két külön fogalom**, a két tartomány közötti kommunikációhoz pedig **routerre / L3 gateway-re** lesz szükség.

---

## 1. Hálózattervezői és rendszergazdai alapok (mi történik valójában?)

Sokan összekeverik a **VLAN-t** és az **IP-tartományt**:

* **VLAN (802.1Q):** Layer 2 (adatkapcsolati) szegmentáció. Külön broadcast domén. Egy `10.0.0.0/24`-es IP-cím önmagában *nem* csinál VLAN-t — csak a címzési sémát adja.
* **Subnet / IP-tartomány (Layer 3):** A logikai címzés (`192.168.16.0/24` vs. `10.0.0.0/24`).
* **Inter-VLAN Routing:** Két különböző VLAN/subnet közötti forgalom csak **routeren (vagy L3 switch-en)** keresztül mehet át.

### A tipikus hiba, amibe bele szoktunk futni
Ha csak átírod a VM IP-jét `10.0.0.x`-re és beállítasz egy VLAN ID-t, de **nincs semmi, ami route-olná** a `192.168.16.0/24` és a `10.0.0.0/24` között (és a `192.168.16.x` kliensek nem tudják, hol van a `10.0.0.0/24`), akkor:
1. A VM nem fog kiérni a netre / a `192.168.16.0/24`-re.
2. Te a `192.168.16.x` gépedről nem fogod elérni a VM-et.

### Két reprodukálható architektúra-opció

| Opció | Mikor jó? | Előny | Hátrány / Figyelendő |
| :--- | :--- | :--- | :--- |
| **A) Fizikai / L3 router (vagy firewall) végzi a routingot** | Van rendes routered/firewallod (pl. OPNsense, MikroTik, UniFi, Cisco) és trunk port a Proxmox felé. | Tiszta, skálázható, éleshez legközelebbi. | A `192.168.16.x` gateway-nek ismernie kell a `10.0.0.0/24` útvonalat (és tűzfal szabály kell). |
| **B) Virtualizált router / pfSense / OPNsense VM a Proxmoxon** | Nem nyúlhatsz a fizikai routerhez, vagy teljesen önálló labor kell. | 100% reprodukálható egyetlen hoston. | Double NAT / aszimmetrikus routing veszély, ha nem jól rakod össze a WAN/LAN lábakat. |

> **Oktatói tanács:** Ha a cél az, hogy a `192.168.16.0/24` tartományból **közvetlenül** (NAT nélkül) elérd a `10.0.0.0/24`-es VM-eket, az **A opció** (vagy egy dedikált L3 router/gateway a `192.168.16.0/24`-en, amelynek van statikus route-ja a `10.0.0.0/24`-re) a legtisztább.

---

## 2. Cél-topológia (példa)

* **Management / Meglévő hálózat:** `192.168.16.0/24` (GW: `192.168.16.1`)
* **Labor VLAN:** `VLAN 100` $\rightarrow$ `10.0.0.0/24` (GW: `10.0.0.1`)
* **Proxmox Host:** `vmbr0` (Linux Bridge, **VLAN aware** bekapcsolva, fizikai NIC trunkon)
* **Teszt VM:** `10.0.0.10/24`, GW: `10.0.0.1`, VLAN Tag: `100`

---

## 3. Reprodukálható kivitelezés lépésről lépésre

### 3.1. Proxmox Bridge (`vmbr0`) ellenőrzése (VLAN-aware)

Nézd meg a `/etc/network/interfaces` fájlt (vagy a GUI-n: `Node -> System -> Network`):

```text
auto lo
iface lo inet loopback

iface eno1 inet manual
# Fizikai trunk port a switch felé (VLAN 16 native/untagged vagy tagged + VLAN 100 tagged)

auto vmbr0
iface vmbr0 inet static
    address 192.168.16.10/24
    gateway 192.168.16.1
    bridge-ports eno1
    bridge-stp off
    bridge-fd 0
    bridge-vlan-aware yes
    bridge-vids 2-4094
```

Ha módosítottad a GUI-n: **Apply Configuration** (vagy `ifreload -a`, ha `ifupdown2` van fent).

### 3.2. Switch / Router oldal (a „láthatatlan” feltétel)

1. A Proxmox felé menő port legyen **Trunk** (engedélyezve a `100`-as VLAN, és a meglévő `192.168.16.0/24` VLAN-ja).
2. A routeren/L3 switch-en legyen **SVI / subinterface** a `VLAN 100`-ra: `10.0.0.1/24`.
3. **Routing & Firewall:**
   * A router automatikusan ismeri mindkét connected hálózatot (`192.168.16.0/24` és `10.0.0.0/24`).
   * A tűzfal engedélyezze a `192.168.16.16.0/24 -> 10.0.0.0/24` irányt (legalább ICMP + SSH/teszt port), és döntsd el, kell-e visszirányú/állapotkövető (`established/related`) szabály.

### 3.3. VM létrehozása / átállítása VLAN 100-ra

Proxmox CLI-vel (reprodukálható példa egy meglévő VM `101` hálózatának átállítására, vagy cloud-inites/új VM-nél):

```bash
# Meglévő VM (pl. 101) net0 interfészének VLAN 100-ra állítása:
qm set 101 --net0 virtio,bridge=vmbr0,tag=100
```

A VM belsejében (Linux példa, Netplan / nmcli / `/etc/network/interfaces`):
* IP: `10.0.0.10/24`
* Gateway: `10.0.0.1`
* DNS: pl. `1.1.1.1` vagy belső DNS

---

## 4. Gyors diagnosztikai checklist (ha valami nem megy)

1. **Látja a VM a saját gateway-ét?**
   * A VM-ből: `ping -c 3 10.0.0.1` és `ip r`.
   * Ha nem megy: rossz a `tag=100`, nem VLAN-aware a `vmbr0`, vagy nincs engedélyezve a VLAN 100 a switch trunkon.
2. **Megy a routing a routeren?**
   * A `192.168.16.x` gépről: `ping -c 3 10.0.0.1` (ha a router válaszol, a L3 elérhetőség megvan).
3. **Megy a végpontok között?**
   * `192.168.16.x` $\rightarrow$ `10.0.0.10`: `nc -zv 10.0.0.10 22` vagy `ping`.
   * Ha a ping megy, de SSH nem: host firewall (`ufw`/`nftables`) vagy ACL.
4. **Aszimmetrikus routing gyanú?**
   * Ha a `192.168.16.0/24`-es kliens *nem* a fő routeren át küldi a csomagot a `10.0.0.0/24` felé (hanem pl. egy külön labor routerre), akkor kell statikus route a kliens/gateway szintjén.

---

## 5. Gyakorló feladat a kollégáknak (Labor: „Izolált Lab VLAN + Kontrollált Elérés”)

### Cél
Készíts el egy **2 VM-es** labor környezetet a `VLAN 100` (`10.0.0.0/24`) hálózaton, úgy, hogy:
1. A két VM tudjon egymással kommunikálni (`10.0.0.10` $\leftrightarrow$ `10.0.0.11`).
2. A VM-ek **elérhetők legyenek** a `192.168.16.0/24` hálózatból **SSH-n (TCP 22)**.
3. A `10.0.0.0/24` hálózatból **ne** lehessen kezdeményezni kapcsolatot a `192.168.16.0/24` felé (csak válaszcsomagok / established mehessenek vissza).

### Feladatok
1. **Hálózat előkészítése:** Ellenőrizd a `vmbr0` VLAN-awareness beállítását és dokumentáld a switch/router trunk + SVI (`10.0.0.1/24`) configját.
2. **VM-ek telepítése:** Hozz létre két VM-et (`lab-web` -> `10.0.0.10`, `lab-app` -> `10.0.0.11`) `tag=100` beállítással.
3. **Tűzfal / ACL szabályok:** Állítsd be a routeren/firewallon a `192.168.16.0/24 -> 10.0.0.0/24` (TCP 22) engedélyezést és a fordított irányú kezdeményezés tiltását.
4. **Bizonyítás (nem elég a „működik”):**
   * Készíts kimenetet/logot: `ip route`, `ping`, `ss -tulpn`, és egy `tcpdump` (vagy firewall hit counter) bizonyítékot a tiltott irányú próbálkozásról.

### Bónusz kihívás (rendszergazda szint)
Próbáld meg ugyanezt **Proxmox Firewall** szinten is megérteni: hol érdemes szűrni (datacenter/node/VM level), és miért veszélyes, ha véletlenül `DROP` helyett `REJECT`-et vagy rossz `vmbr` taget állítasz be egy távoli management VM-en?
