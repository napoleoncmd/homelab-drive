#!/bin/bash
set -euo pipefail
trap 'echo "Setup stopped at line $LINENO. Check the error above." >&2' ERR
die(){ echo "$*" >&2; exit 1; }
[[ $EUID == 0 ]] || die "Run with sudo."
lsblk -o NAME,SIZE,FSTYPE,LABEL,UUID,MOUNTPOINTS
read -rp "UUID of a trusted ext4 data partition: " uuid
[[ $uuid =~ ^[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$ ]] || die "Invalid UUID."
disk=/dev/disk/by-uuid/$uuid
mp=/mnt/homelab-drive
cfg=/etc/samba/smb.conf
[[ -b $disk && $(blkid -s TYPE -o value "$disk") == ext4 ]] || die "ext4 drive missing."
iface=$(ip -4 route show default | awk 'NR==1{print $5}')
case "$iface" in en*|eth*|wl*) ;; *) die "Cannot identify home network.";; esac
net=$(ip -4 route show dev "$iface" proto kernel scope link | awk 'NR==1{print $1}')
[[ $net =~ ^(192\.168\.|10\.|172\.(1[6-9]|2[0-9]|3[01])\.)[0-9.]+/[0-9]+$ ]] || die "No private LAN found."
addr=$(ip -4 -o addr show dev "$iface" scope global | awk 'NR==1{split($4,a,"/");print a[1]}')
read -rp "Allow clients to write and delete files? [y/N] " write
readonly_mode=yes
if [[ $write == [yY] ]]; then readonly_mode=no; fi
echo "Share $mp/Shared on $iface with password access from $net."
read -rp "Is this your trusted home network? [y/N] " answer
[[ $answer == [yY] ]] || exit 1
if findmnt -rn -S "$disk" >/dev/null && ! findmnt -rn -M "$mp" -S "$disk" >/dev/null; then
 die "Drive already mounted elsewhere. Close files and unmount it in Files first."
fi
[[ ! -L $mp ]] || die "Unexpected mount symlink."
mkdir -p "$mp"
if ! mountpoint -q "$mp"; then
 [[ -z $(ls -A "$mp") ]] || die "Mount directory is in use."
 chmod 000 "$mp"
fi
entry="UUID=$uuid $mp ext4 defaults,nofail,nodev,nosuid,x-systemd.device-timeout=10s 0 2"
if ! grep -Fxq "$entry" /etc/fstab; then
 if grep -Eq "$uuid|[[:space:]]$mp[[:space:]]" /etc/fstab; then die "Conflicting fstab entry."; fi
 cp -a /etc/fstab "/etc/fstab.before-homelab-drive-$(date +%s)"
 printf '\n%s\n' "$entry" >> /etc/fstab
 systemctl daemon-reload
fi
mountpoint -q "$mp" || mount "$mp"
findmnt -rn -M "$mp" -S "$disk" || die "Wrong drive mounted."
if ! command -v smbd >/dev/null || ! command -v setfacl >/dev/null; then
 apt-get update
 apt-get install -y samba acl
fi
if ! id homelabshare &>/dev/null; then
 useradd -c homelab-drive --system --user-group --no-create-home --shell /usr/sbin/nologin homelabshare
fi
[[ $(getent passwd homelabshare | cut -d: -f5,7) == homelab-drive:/usr/sbin/nologin ]] || die "Account name in use."
folder=$mp/Shared
[[ ! -L $folder ]] || die "Unexpected symlink."
if [[ ! -e $folder ]]; then
 install -d -m 0700 -o homelabshare -g homelabshare "$folder"
fi
[[ ! -L $folder && $(stat -c %U "$folder") == homelabshare ]] || die "Existing Shared folder left untouched. Check ownership."
if ! runuser -u homelabshare -- test -x "$mp"; then
 setfacl -m u:homelabshare:--x "$mp"
fi
runuser -u homelabshare -- bash -c 'p=$(mktemp "$1/.test.XXXXXXXX") && rm "$p"' _ "$folder"
echo "Choose the Samba password. Typing will be hidden."
smbpasswd -a homelabshare
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
sed '/^# BEGIN managed homelab-drive$/,/^# END managed homelab-drive$/d' "$cfg" > "$tmp"
if grep -Eiq '^\s*\[homelab-drive\]' "$tmp"; then die "Share name already in use."; fi
cat >> "$tmp" <<CONF

# BEGIN managed homelab-drive
[homelab-drive]
    path = $folder
    valid users = homelabshare
    guest ok = no
    read only = $readonly_mode
    hosts allow = $net 127.0.0.1
    hosts deny = ALL
    create mask = 0600
    directory mask = 0700
    wide links = no
# END managed homelab-drive
CONF
testparm -s "$tmp" >/dev/null
cp -a "$cfg" "$cfg.before-homelab-drive-$(date +%s)"
cat "$tmp" > "$cfg"
systemctl enable --now smbd
systemctl reload smbd
if command -v ufw >/dev/null && LC_ALL=C ufw status | grep -q '^Status: active'; then
 ufw allow in on "$iface" from "$net" to any port 445 proto tcp
fi
systemctl is-active smbd
echo "Connect to smb://$addr/homelab-drive as homelabshare"
printf 'Windows: \\\\\\\\%s\\\\homelab-drive\n' "$addr"
