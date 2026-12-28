# homelab-drive

Share a single folder on an Ubuntu computer with devices on your home network. Choose read-only access or allow everyone with the password to create, change and delete files.

## Setup

Use a trusted, backed-up ext4 data partition on a standalone Ubuntu host with systemd and a private IPv4 LAN. Unmount the partition first. Review the script before running it as root.

```bash
sudo bash setup.sh
```

1. Copy the UUID from the partition list. Check its size and label carefully.
2. Choose write access and confirm the detected network. Cancel if the subnet is wrong.
3. Set a unique Samba password for the shared account **homelabshare**.
4. Open the address printed by the installer in Windows Explorer or Finder. Save the credentials on trusted devices to reconnect automatically.

Only the Shared directory is exported. The installer stops if an existing Shared directory belongs to another user. It never formats a partition.

## System changes

The script adds a boot mount at /mnt/homelab-drive, installs Samba and ACL tools as needed, creates a system account and grants it directory traversal. It tests writing to Shared even in read-only mode. It validates Samba configuration before applying it and allows TCP 445 from the selected subnet if UFW is active. Review any existing firewall rules and Samba shares separately.

Rerunning setup resets the shared password. To change only the password, run `sudo smbpasswd homelabshare`. Update saved credentials on each device afterward.

Setup can leave partial changes on failure. Check the timestamped backups beside /etc/fstab and /etc/samba/smb.conf before reverting changes. Keep the drive mounted while serving files. Never expose SMB to the internet.

Experimental. Test on a spare drive before relying on it.
