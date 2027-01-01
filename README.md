# samba-ad-dc-installer-interactive
samba-ad-dc-installer-interactive

sudo apt update
sudo apt install -y locales language-pack-hu language-pack-kde-hu

LC_ALL=hu_HU.UTF-8 xdg-user-dirs-update --force

## Linux rendszer és felhasználó lekérdezése

A `linux_info.sh` tesztprogram kiírja a Linux disztribúció nevét és az aktuális
folyamatot futtató felhasználót:

```bash
bash linux_info.sh
```

Vagy futtathatóvá téve:

```bash
chmod +x linux_info.sh
./linux_info.sh
```
