# Dotfiles

Dotfiles for my NixOS systems, managed by [chezmoi](https://github.com/twpayne/chezmoi).

## Installation

Boot into a minimal NixOS ISO, connect to Wi-Fi with `nmtui` if needed, then run this command to install the base system:

```sh
nix run github:taylorstools/dotfiles?dir=nixos#install --extra-experimental-features "nix-command flakes"
```

This will ask you to select a drive for your NixOS system to be installed to. If `taylorpc` is selected as the host, the script will ask you if you plan on dual-booting on the drive. If you say yes, it will then prompt you either for the size of the Linux partition you want to create, so you can install Windows to the unallocated space later, or ask if you want to install NixOS to existing unallocated space on the drive. If the former, it wipes the drive and creates the Linux partition to be the size you specified. If the latter, it installs NixOS to the unallocated space without deleting any other partitions. And if you selected either of the HTPCs, the entire drive is wiped and used for NixOS. Before making any changes to the drive, the installation script also gives you a chance to review `disko.nix`, so you can make any adjustments as needed.

Once the installation finishes, boot into the new system and log in with the credentials you set previously. Connect to Wi-Fi again with `nmtui` if needed, then run the post-install script:

```sh
nix run github:taylorstools/dotfiles?dir=nixos#postinstall
```

When the post-install script is complete, you will see a message that asks if you want to power down the system, so that you can enable Secure Boot.

## Secure Boot

The post-install script prepares the system for Secure Boot with [Lanzaboote](https://github.com/nix-community/lanzaboote). After the post-install script runs and powers down your system, go into your BIOS setup to enable Secure Boot. Steps vary by manufacturer.

### HP

1. Mash F10 to get into BIOS.
2. Security tab > BIOS Sure Start > Disable "Sure Start Secure Boot Keys Protection".
3. Security tab > Create BIOS Administrator Password. Go through the steps to create a BIOS admin password.
4. Security tab > Secure Boot Configuration > Enable "Secure Boot".

Save and exit. HP may ask you to type in a 4 digit number for authorization. Do that, then immediately boot back into the BIOS:

1. Security tab > Secure Boot Configuration > Enable "Clear Secure Boot keys"
2. Security tab > Secure Boot Configuration > Enable "Enable MS UEFI CA key"

Then save and exit. Enter the 4 digit PIN from HP for authorization, and then your system should boot into NixOS without any issues.

### Asus

1. Mash F2 to get into BIOS.
2. Press the "Advanced Settings" button in the corner or press F7 to jump right into it.
3. Security tab > Secure Boot > set "Secure Boot Control" to Enabled.
4. Security tab > Secure Boot > Expert Key Management > Reset to Setup Mode.

Then save and exit, your system should boot into NixOS without any issues.

### Other Manufacturers

Refer to Lanzaboote's documentation for steps on enabling Secure Boot if you are trying to do this on another computer: [Enable Secure Boot](https://nix-community.github.io/lanzaboote/getting-started/enable-secure-boot.html).

### Enroll Keys in NixOS

After enabling Secure Boot, your system should boot into NixOS. Open a terminal and enroll keys:

```sh
sudo sbctl enroll-keys --microsoft
```

Then reboot.

## Verify Secure Boot

After you reboot, verify the state of Secure Boot on your system:

```sh
~ > sbctl status
Installed:	✓ sbctl is installed
Owner GUID:	3d950534-810e-4350-80a6-2b1a65ef4bef
Setup Mode:	✓ Disabled
Secure Boot:	✓ Enabled
Vendor Keys:	microsoft
```

If Secure Boot is enabled, you are good.

## LUKS unlock at boot

Every host encrypts its root with LUKS2. How you get past that at boot differs by machine, deliberately:

| Host | Unlock | Why |
| --- | --- | --- |
| `livingroompc`, `bedroompc` | Clevis: Tang + TPM2 (PCR 0+7) | HTPCs across the room, no LUKS prompt. Tang means the disk only opens on the home network, the TPM half that it only opens inside this machine's signed boot. When Clevis can't unlock, they ask for a TPM2 PIN, as `taylorpc` does |
| `taylorpc` | TPM2 + PIN at a Plymouth prompt, with a recovery key as the fallback | Laptop that leaves the house, so the disk should not open itself. The PIN only works with this laptop's TPM, which limits guesses, so it can be short |

A fresh install always starts on the passphrase: `install.sh` formats the volume with a passphrase keyslot and nothing else. The scripts below replace it: on the HTPCs both of them, Clevis first, and on the laptop only the PIN one.

### Network-bound unlock (HTPCs)

On the HTPCs, run the below script only after enrolling Secure Boot keys and enabling Secure Boot. On a host that only connects to Wi-Fi, make sure it's on the correct Wi-Fi network that will be used to enable autounlock.

```sh
"$HOME/scripts/luks-clevis-autounlock.sh" --enable
```

Run it again if an HTPC stops unlocking on its own after a BIOS update or a Secure Boot change. It tests what is there and redoes only what no longer works. Once the install passphrase is gone, give it the recovery key when it asks for a passphrase.

### TPM2 + PIN unlock (all hosts)

1. Add a recovery key and a TPM keyslot with a PIN. The script offers to save the recovery key to a folder off the machine, such as `smb://tower.lan/taylornas`. Skip that to save it yourself, and it asks for the key back.

   ```sh
   "$HOME/scripts/luks-tpm-pin.sh" --enable
   ```

2. Reboot and unlock with the PIN. On an HTPC, Clevis unlocks before the PIN is needed, so take the network away for this one boot: unplug the cable on `livingroompc`, or stop Tang for `bedroompc`, which is on Wi-Fi.
3. Give the network back, then remove the install passphrase. Until this is done, the disk can still be opened with it, without the TPM. The script asks for the recovery key first, which can be the address of the file it was saved to, with `%20` for any spaces: `smb://tower.lan/taylornas/Recovery%20Keys/<file>`. It may ask for the NAS login.

   ```sh
   "$HOME/scripts/luks-tpm-pin.sh" --finish
   ```

On the HTPCs, Clevis keeps trying while the PIN prompt is up, and unlocks without the PIN once Tang answers.

After five wrong PINs, or if the TPM can't be used, the prompt takes the recovery key instead. It looks the same, because the splash shows no prompt text.

Wrong PINs add up across boots, and after enough of them the TPM locks itself for a while. Clevis needs the same TPM, so until it unlocks an HTPC won't open on its own either, and only the recovery key works.

With Secure Boot on, the PIN is tied to its state and keys, so it stops working if they change. After that, or after turning Secure Boot on, clearing the TPM or replacing the board, make the TPM keyslot again. This needs the recovery key:

```sh
"$HOME/scripts/luks-tpm-pin.sh" --reenroll
```

To replace the recovery key, for example after someone else has seen it, use `--new-recovery-key`. To see what is enrolled without changing anything, use `--status`.

## Manual Post-Install Steps

What is left once the system is otherwise finished, meaning Secure Boot keys enrolled, and TPM2 + PIN unlock set up, along with network-bound unlock on the HTPCs.

### Reconnect the backup (all hosts)

Every host sends its `/home` to the NAS hourly (`zfs-backup.nix`). A reinstall or new device being setup as an existing host breaks that, because the new install has a new SSH key the NAS doesn't accept, and a new `/home` that syncoid won't write over the old backup. **Until this is run, that host has no working backup.** On the HTPCs that includes the Ventoy USB backup, which uses the same key.

```sh
"$HOME/scripts/reconnect-backup.sh"
```

It prints the new key to paste into Unraid (Users > root > SSH authorized keys, on its own line, keeping the ones already there), then:

1. Restores SSH and GPG keys, keyrings and wallets, Sunshine and Moonlight pairings, Remmina connections, and Claude's login, settings and Code/Cowork sessions from the old backup, without asking. Quit Claude Desktop first. Anything it replaces is kept in `~/replaced-by-restore-<date>`.
2. Asks to rename the old backup on the NAS, so new ones can start. It keeps its whole history and never expires, so it can be manually removed from the NAS when it is no longer needed.

Everything else in the home directory is restored by hand from the renamed backup. The script prints the command to copy a folder back. Log out and back in when it finishes.

To check a host at any time without changing anything:

```sh
"$HOME/scripts/reconnect-backup.sh" --check
```

To set up a new laptop next to an old one, copy the keys, connections and sessions from the old one's backup:

```sh
"$HOME/scripts/reconnect-backup.sh" --from taylorpc
```

It only reads that backup, and still needs this host's key added in Unraid. It takes SSH and GPG keys, Remmina connections and Moonlight pairings, and adds the other host's Claude Code sessions to the ones already here. Quit Claude Desktop first. The keyring, Claude's login and settings, and Cowork sessions are not copied, so this host's logins keep working, but Remmina may ask for passwords once.

It asks whether this machine replaces the other one: if both stay in use, Sunshine's pairings are left out, because Moonlight would take the two for one PC. This host's own backup is separate, so run the script without `--from` as well.

After a restore without `--from`, the keyring, wallet and Sunshine steps below should already be done. Check them rather than redoing them.

### Login keyring (taylorpc)

`taylorpc` is setup so that the LUKS PIN is treated like the login password for the computer on cold boots/reboots. When the PIN is entered, the system boots to the desktop without another lockscreen to authenticate against. Because of this, there is no lock screen to unlock a keyring. As a result, the login and default keyring on the laptop should be blank (on a new PC, opening an app like Google Chrome or Bitwarden should prompt to create the keyring password for the first time). If one is accidentally set, it can be deleted like so:

```sh
rm -f ~/.local/share/keyrings/login.keyring ~/.local/share/keyrings/user.keystore
```

Alternatively, the login keyring can be removed with a tool like seahorse.

### KWallet (HTPCs)

On the HTPCs, pretty much the same problem as on the laptop exists. The HTPCs automatically login to KDE Plasma with SDDM, so the wallet password must also be created as empty.

### Sunshine (all hosts)

**Skip this if `reconnect-backup.sh` restored `~/.config/sunshine`.** The login, certificate and pairings came back with it. It is only needed on a host with no backup to restore from.

`services.sunshine` starts the daemon with the session and opens the firewall, but the web UI credentials, the TLS certificate and every client pairing live in `~/.config/sunshine/`. Without a restore, a new install has none of them, and its new certificate invalidates the old pairings.

```sh
systemctl --user status sunshine
```

Open <https://localhost:47990>, accept the self-signed certificate warning, and set the web UI username and password on the first-run screen.

Then pair each client: add the host in Moonlight, and enter the PIN it shows on the web UI's PIN tab. Pairing is per client and per install, so every one has to be redone, including the laptop's own `moonlight-qt` against each HTPC, which is the direction that is easy to forget.

### Fingerprints (taylorpc)

The lock screen takes a fingerprint as well as the password. Enrolled fingers don't survive a reinstall, so add them again on a new install. Each command enrolls one finger: it asks for the login password, then for the finger several times until it reports `enroll-completed`.

Right thumb:

```sh
fprintd-enroll -f right-thumb
```

Right index finger:

```sh
fprintd-enroll -f right-index-finger
```

Right middle finger:

```sh
fprintd-enroll -f right-middle-finger
```

For the other hand, use `left-` instead of `right-`. To see which fingers are enrolled:

```sh
fprintd-list "$USER"
```

To try them without locking the session, open the lock screen preview. An enrolled finger closes it, and so does Esc:

```sh
qs ipc call lock preview
```

Fingerprints only unlock the lock screen. `sudo` and the LUKS PIN at boot don't use them.

## Per-host configuration files

Four files are owned by `/etc/nixos`. The dotfiles repo only holds a copy:

- `hardware-configuration.nix`
- `hostid.nix`
- `disko.nix`
- `initrd-wifi.cred` (wifi-only HTPCs; written by `luks-clevis-autounlock.sh`)

The `update` alias and the autoupgrade service both copy `/etc/nixos` over the repo copy immediately before every rebuild. **Editing the repo copy by hand does not survive.** The next rebuild overwrites it and commits the overwrite. Change these through `/etc/nixos`.

Each of these belongs to one machine, so only that machine should ever change the repo copy. Copying one into the repo from another machine gives the next pull on the owner a version it did not make, and a conflict when it has its own uncommitted copy staged. `initrd-wifi.cred` is encrypted to its machine's TPM, so it is safe in a public repo, and every seal produces different bytes even with the same settings.