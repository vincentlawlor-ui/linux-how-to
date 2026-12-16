# Linux Mint Cinnamon on the MacBookPro14,3

**Installation, hardware remediation and recovery runbook**  
Validated on 15–16 December 2026 | Linux Mint 22.3 Zena | Revision 1.0

## 1. Scope and verified baseline

This records the successful installation on one 2017 15-inch MacBook Pro, using the terminal output and functional tests from the installation session. Commands marked **proposed** were not executed on that MacBook. This is a hardware-specific procedure, not generic Apple Linux installation guidance. In particular, this is a T1 machine, not T2.

| Item | Known-good configuration |
|---|---|
| Model | MacBookPro14,3; board Mac-551B86E5744E2388 |
| Firmware | Apple UEFI 194.0.0.0.0 |
| CPU | Intel Core i7-7820HQ (4 cores, 8 threads) |
| RAM | 16 GiB |
| SSD | Apple SM0512L, 512 GB nominal (465.92 GiB) |
| Display | 2880 × 1800, 60 Hz |
| Graphics | Intel HD 630 (`i915`), AMD Polaris11 (`amdgpu`); internal display on AMD |
| Distribution | Linux Mint 22.3, Ubuntu 24.04 noble base |
| Desktop | Cinnamon 6.6.9, X11, LightDM 1.30.0 |
| Kernel | `7.0.0-44-generic` |
| Kernel source | `linux-hwe-7.0` version `7.0.0-44.44~24.04.1` |
| Wi-Fi | BCM43602, PCI 14e4:43ba; subsystem 106b:0173; `brcmfmac` |
| Audio | CS8409 / CS42L83, subsystem 0x106b3900; PipeWire 1.0.5 |
| T1 recovery | `t1-revive` 0.1.5, commit `eb70a63` |
| Touch Bar | `AJ-dev-i60/t1-touchbar` commit `20d65c7`, `apple-ib-drv/0.1` |
| Audio DKMS | `davidjo/snd_hda_macbookpro` commit `1931615`, version 0.1 |
| ACPI DKMS | `acpi-call/1.2.2` |
| Storage layout | `/dev/nvme0n1p1` EFI (511 MiB), `/dev/nvme0n1p2` ext4 root, 2 GiB swapfile |

### Results

Original 15 checks: 8 passed, 7 failed. All original failures were subsequently addressed. Final regression checklist: 11 passed, zero failed, one not tested. No claim is made that every hardware feature or future kernel version works.

| Initial hardware check | Live / initial | Final evidence |
|---|---|---|
| Retina display and scaling | Pass | Working |
| AMD graphics | Pass | Hardware acceleration confirmed |
| Keyboard | Pass | Working |
| Trackpad and gestures | Pass | Working |
| Touch Bar and Escape | Fail | Full controls tested, pass |
| Keyboard backlight | Fail | Native interface and Touch Bar controls pass |
| Screen brightness | Fail | Native interface and Touch Bar controls pass |
| 2.4 GHz Wi-Fi | Fail | Networks discovered; association not separately reported |
| 5 GHz Wi-Fi | Fail | Connected without Ethernet, pass |
| Ethernet | Pass | Working |
| Internal speakers | Fail | Working, including after suspend |
| Headphone socket | Pass | Post-audio-driver regression and automatic switching not tested |
| Bluetooth | Pass | Pairing pass |
| Webcam | Fail | Camera working after T1 recovery |
| Suspend and resume | Pass | Pass after remediation |

Additional checks: microphone capture restored by profile reset; playback-stop retest and post-resume recording pass. Cold boot, T1 persistence, automatic Cinnamon startup, external firmware backup and final Timeshift snapshot all pass.

## 2. Preparation and clean install

- Back up personal files, and **before erasing the disk** preserve any existing `EFI/APPLE` directory (see section 7). The installer erased the Apple EmbeddedOS firmware in this session. Keep the encrypted archive off the internal SSD.
- Prepare a Mint Cinnamon 64-bit USB from the [official download page](https://linuxmint.com/download.php); verify ISO checksum/signature using [Mint's instructions](https://linuxmint-installation-guide.readthedocs.io/en/latest/verify.html). Use Etcher or equivalent. Keep an external USB keyboard, Ethernet adapter and mains power available.
- Boot holding Option (⌥); choose EFI Boot. Test hardware in the live environment before installing.
- A clean install was selected for this experimental laptop. **Erase disk destroys existing partitions and data**; do not select it for a dual-boot or data-preservation installation.
- Install multimedia codecs if desired, reboot, update packages. Do not blindly upgrade kernels once the custom audio module is installed; see section 12.

```bash
sudo apt update
sudo apt upgrade
sudo reboot
```

Baseline checks:

```bash
cat /etc/os-release
uname -r
inxi -Fxxxz
lspci -nnk | grep -A4 -i network
lsusb -d 05ac:
lsmod | grep -E 'apple|ibridge'
ls -l /sys/class/backlight/ /sys/class/leds/
aplay -l
```

Create an initial Timeshift snapshot before modifying drivers. RSYNC snapshots on the internal SSD are convenient but not a substitute for an external backup and do not reliably preserve the EFI partition.

## 3. Broadcom Wi-Fi

### Symptoms and diagnosis

`brcmfmac` bound correctly and created `wlp3s0` but scan results were empty. No rfkill blocks. Logs showed missing `brcmfmac43602-pcie.txt`, missing model-specific binary, missing CLM and TXCAP blobs, and successful generic firmware loading. The driver reported fallback MAC `00:90:4c:0d:f4:3e`.

```bash
cat /proc/cmdline
rfkill list
nmcli device status
sudo dmesg | grep -Ei 'brcmfmac|DMAR|IOMMU'
ip link show wlp3s0
```

### 3.1 IOMMU workaround

If matching the observed configuration, back up GRUB, edit its default kernel parameters, preserving any unrelated options:

```bash
sudo cp -a /etc/default/grub /etc/default/grub.before-wifi
sudoedit /etc/default/grub
# GRUB_CMDLINE_LINUX_DEFAULT="quiet splash iommu=pt"
sudo update-grub
sudo reboot
cat /proc/cmdline
```

`iommu=pt` was active in the working configuration; it alone did not restore scanning on Mint. It reduces DMA isolation for devices using passthrough. Do not disable IOMMU globally. To roll back, remove only the added argument and run `sudo update-grub`.

### 3.2 Regulatory domain and NVRAM

```bash
sudo apt install -y iw curl ethtool
sudo iw reg set IE
nmcli radio wifi on
nmcli device wifi rescan
sleep 5
nmcli -f SSID,FREQ,SIGNAL device wifi list
```

The temporary IE setting restored discovery of two 2.4 GHz networks. IE is the appropriate jurisdiction for the tested machine; use the actual country elsewhere. Obtain the already-tested NVRAM file from your private backup if possible. Otherwise the source used was:

```bash
curl -fL https://gist.githubusercontent.com/MikeRatcliffe/9614c16a8ea09731a9d5e91685bd8c80/raw -o ~/nvram.txt
grep -E '^(macaddr|ccode|regrev|boardtype|boardrev|devid|aa2g|aa5g)=' ~/nvram.txt
sudo ethtool -P wlp3s0
```

Observed fields: boardtype `0x61b`, boardrev `0x1421`, devid `0x43ba`, ccode `00`, regrev `245`, aa2g and aa5g `7`. The downloaded file has a placeholder MAC. Use the genuine address from **this machine's private backup**, not another Mac's address or the Broadcom fallback. If unavailable, a locally administered unique unicast address is an alternative, not a recovery of the original MAC. The successful address is deliberately omitted from this shareable runbook. Do not assume a community NVRAM file is calibrated for every card.

```bash
# Set MAC first to your verified address (not the literal placeholder).
read -r -p 'Verified Wi-Fi MAC: ' MAC
[[ $MAC =~ ^([[:xdigit:]]{2}:){5}[[:xdigit:]]{2}$ ]] && 
  sed -i "s/^macaddr=.*/macaddr=$MAC/" ~/nvram.txt
grep '^macaddr=' ~/nvram.txt
# Stop if it is not the expected address.
sudo install -m 644 --backup=numbered ~/nvram.txt /lib/firmware/brcm/brcmfmac43602-pcie.txt
printf '%s\n' 'options cfg80211 ieee80211_regdom=IE' | sudo tee /etc/modprobe.d/cfg80211-regdom.conf
sudo update-initramfs -u -k "$(uname -r)"
sudo reboot
```

A live reload of `brcmfmac` before regenerating initramfs would be a useful future diagnostic, but was not tested in this session. Maintain Ethernet connectivity. Do not install Broadcom STA on top of this working setup. Missing optional blobs remained after successful recovery.

```bash
sudo ethtool -P wlp3s0
iw reg get
nmcli -f SSID,FREQ,SIGNAL device wifi list --rescan yes
sudo dmesg | grep brcmfmac
```

Observed global domain IE; phy domain 99 remained. Networks at 2417/2462 and 5180/5580 MHz appeared. Verify actual 5 GHz association by connecting in Cinnamon and unplugging Ethernet:

```bash
iw dev wlp3s0 link
ping -c 5 1.1.1.1
ping -c 5 google.ie
```

Back up the working file and configs privately:

```bash
mkdir -p ~/macbook-linux-backup/wifi
cp ~/nvram.txt /etc/modprobe.d/cfg80211-regdom.conf /etc/default/grub ~/macbook-linux-backup/wifi/
```

Copy to external storage. The NVRAM contains the machine's MAC address.

### Branch: black screen after reboot

Do not assume the Wi-Fi change broke the kernel. A text console was accessible; LightDM restart recovered the desktop. See section 5. If kernel boot truly fails, use GRUB's one-time edit to append `module_blacklist=brcmfmac` and remove `quiet splash`. Boot with Ctrl+X or F10, use an external keyboard if needed. This recovery branch was proposed, not needed in the successful session.

To undo Wi-Fi changes, restore any pre-existing NVRAM backup (if none existed, move the new file aside), remove the added regulatory configuration, regenerate the current initramfs, reboot. Do not delete firmware binaries.

## 4. Screen and keyboard brightness

Native interfaces were present even while Touch Bar was blank. Screen had been 10%, keyboard 0%.

```bash
sudo apt install -y brightnessctl
brightnessctl --list
sudo brightnessctl -d gmux_backlight set 50%
sudo brightnessctl -d 'spi::kbd_backlight' set 50%
```

Both visibly changed. No additional backlight driver required. Normal Touch Bar brightness control passed after section 8.

## 5. Recurring black graphical screen: LightDM

Symptom: Mint logo flashes, then black display; Linux is still running. With external keyboard press Ctrl+Alt+F3, log in. `sudo chvt 7` was suggested; **restarting LightDM is the confirmed recovery**. Restarting it terminates existing graphical sessions; save work first when possible.

```bash
systemctl status lightdm --no-pager -l
sudo brightnessctl -d gmux_backlight set 50%
sudo chvt 7
# If still black, return to Ctrl+Alt+F3:
sudo systemctl restart lightdm
```

Diagnostics:

```bash
sudo journalctl -b -u lightdm --no-pager
sudo journalctl -b -p err --no-pager
sudo journalctl -b -k --no-pager | grep -Ei 'amdgpu|i915|gmux|drm|backlight' | tail -80
sudo journalctl -b --no-pager | grep -i plymouth
```

Observed boot timeline: 23:11:25 Intel i915 starts; 23:11:26 Intel eDP detection fails and LightDM starts; 23:11:29 AMD initialises and becomes primary framebuffer; 23:11:30 greeter session opens; 23:19:23 restart restores desktop. This supports a graphics startup race, not a proven precise root cause. Keyring messages were also present during successful login.

Confirmed workaround:

```bash
sudo mkdir -p /etc/systemd/system/lightdm.service.d
sudo tee /etc/systemd/system/lightdm.service.d/10-gpu-delay.conf >/dev/null <<'CONF'
[Service]
ExecStartPre=/usr/bin/sleep 8
CONF
sudo systemctl daemon-reload
systemctl cat lightdm.service
sudo reboot
```

Warm boot and full cold boot passed. Leave in place. Early KMS or a proper DRM readiness dependency is a potential refinement, not tested. Avoid blacklisting Intel or using `nomodeset` as a permanent fix.

Rollback:

```bash
sudo rm /etc/systemd/system/lightdm.service.d/10-gpu-delay.conf
sudo systemctl daemon-reload
```

## 6. Apple T1 EmbeddedOS regeneration

### 6.1 Determine if necessary

```bash
lsusb -d 05ac:
sudo find /boot/efi -maxdepth 5 -type f
modinfo apple_ib_tb
modinfo apple_ib_als
```

`05ac:1281` means recovery mode. `05ac:8600` is operational iBridge. On the clean install, EFI contained only `EFI/ubuntu` and `EFI/BOOT`. Native Touch Bar modules queried were absent.

**If already booted at 8600 and firmware files are intact, do not regenerate.** If the same machine has an encrypted EFI backup, consider restoring it before regeneration (section 7; restore branch untested). Keep power and Ethernet connected. Disconnect other Apple mobile devices; avoid suspend. Firmware restore is not a routine driver installation.

### 6.2 Prerequisites and EFI backup

```bash
sudo apt install -y build-essential git dkms linux-headers-$(uname -r) \
 autoconf automake libtool pkgconf patch libzip-dev libusb-1.0-0-dev \
 libssl-dev libcurl4-openssl-dev zlib1g-dev libreadline-dev acpi-call-dkms curl
sudo modprobe acpi_call
lsmod | grep acpi_call
ls -l /proc/acpi/call
dkms status
mkdir -p ~/macbook-linux-backup/t1
sudo tar -czf "$HOME/macbook-linux-backup/t1/efi-before-recovery.tar.gz" -C /boot/efi .
sudo tar -tzf "$HOME/macbook-linux-backup/t1/efi-before-recovery.tar.gz"
```

Ensure the backup is on external storage before firmware work; if it contains existing Apple data, encrypt it. Check `findmnt /boot/efi` and `df -h /boot/efi`.

### 6.3 Build pinned recovery stack

```bash
cd ~
git clone https://github.com/niconistal/t1-revive.git
cd t1-revive
git checkout eb70a63
git log -1 --oneline
bash build.sh
sudo bin/t1-revive preflight
```

The patched vendored stack compiled successfully. Preflight reported 24 OK, 1 problem: automatic package checking is Arch-only. Manually confirm the equivalents installed, kernel headers, ACPI call, Apple signing/CDN connectivity, verified toolchain, writable ESP, free space and FRST method. Do not disregard other failures. FRST was `\_SB.PCI0.XHC1.RHUB.ASOC.FRST`. Available ESP space was 504 MiB.

### 6.4 Avoid system usbmuxd interference

Check installed rules and service. The distribution service was inactive but its udev rules matched T1 8600 and set `bConfigurationValue=0`.

```bash
systemctl status usbmuxd --no-pager
grep -nE '8600|bConfigurationValue' /usr/lib/udev/rules.d/*usbmux* /etc/udev/rules.d/*usbmux* 2>/dev/null
sudo systemctl mask --now usbmuxd.service
# Do not overwrite an existing local rule without inspecting/backing it up.
sed 's#|5ac/8600/\*##g' /usr/lib/udev/rules.d/39-usbmuxd.rules | \
 sudo tee /etc/udev/rules.d/39-usbmuxd.rules >/dev/null
sudo udevadm control --reload-rules
systemctl is-enabled usbmuxd.service
systemctl is-active usbmuxd.service
grep -n '8600' /etc/udev/rules.d/39-usbmuxd.rules
```

Expected masked, inactive, and no 8600 matches. Rule override preserves other device matches but masking the service can disrupt iPhone/iPad connections. This remains intentional technical debt. Restoring normal usbmuxd operation is not tested; if needed, review the override and unmask only after confirming T1 does not match competing rules (do not blindly delete the override).

### 6.5 Dry run and actual recovery

```bash
cd ~/t1-revive
sudo bin/t1-revive regenerate --dry-run
sudo bin/t1-revive regenerate
```

Review prompts; do not use `--no-confirm`. The dry run deliberately reports missing artifacts and skipped gates. No real restore takes place in dry run. The actual run downloads and verifies Apple's EmbeddedOSFirmware.pkg, provisions FDR, resets, personalises, resets, boots and stages EFI files after confirmation. The session took 245 seconds. Do not unplug or sleep the machine. If failure occurs, retain private logs and follow upstream guidance for a full power cycle and `regenerate --from STEP`; do not blindly restart or stage incomplete data. Never share private logs, FDR data, tickets or device identifiers.

Confirmed output: both restore stages exit 0, FDR replay identical, booted USB ID 8600 stable with no fallback, three EFI files verified. The boot image size differed slightly from reference; the tool accepted and verified it. Missing `apple_touchbar` did not prevent successful regeneration. Handover reported t1bridge not installed; intentionally used a different driver below.

```bash
lsusb -d 05ac:
sudo ls -lh /boot/efi/EFI/APPLE/EMBEDDEDOS/
sudo bin/t1-revive status
```

Expected `05ac:8600`, `combined.memboot` (30,667,296 bytes in this run), `FDRData` (152,814), `version.plist` (517). Sizes are observed values, not universal requirements. Logs under `/var/log/t1-revive`; private state `/var/lib/t1-revive/private`.

## 7. Preserve the T1 firmware — mandatory before another disk wipe

Confirmed backup procedure:

```bash
mkdir -p ~/macbook-linux-backup/t1
sudo tar -czf - -C /boot/efi EFI/APPLE | \
 gpg --symmetric --cipher-algo AES256 \
 --output ~/macbook-linux-backup/t1/EFI-APPLE-MacBookPro14-3.tar.gz.gpg
gpg --decrypt ~/macbook-linux-backup/t1/EFI-APPLE-MacBookPro14-3.tar.gz.gpg | tar -tzf -
```

Confirm both commands completed without errors (for new scripts, use `set -o pipefail`). Copy archive to external USB and verify there too. Keep passphrase separately. Off-machine backup was confirmed in final acceptance tests. The data is personalised for this Mac only. Never publish or reuse another machine's firmware.

### Future reinstall recovery branch (proposed, untested)

Before regenerating, check whether you can restore the same-machine encrypted backup to the correctly mounted writable EFI system partition. Verify archive integrity and inspect extracted files in a private temporary directory first; ensure it contains only `EFI/APPLE/EMBEDDEDOS` and expected files. Keep a backup of any existing EFI data. Restore **only** `EFI/APPLE`, not the complete prior distribution's bootloader. For example, after checking the archive contents and verifying the target ESP with `findmnt /boot/efi`:

```bash
# Run in Bash; use actual external archive path.
set -o pipefail
backup=/path/to/EFI-APPLE-MacBookPro14-3.tar.gz.gpg
work=$(mktemp -d)
chmod 700 "$work"
gpg --decrypt "$backup" > "$work/efi.tar.gz" && tar -tzf "$work/efi.tar.gz"
# Inspect listing. Stop on unexpected paths, symlinks, or errors.
# Only continue if the target has no EFI/APPLE and archive is trusted.
tar -xzf "$work/efi.tar.gz" -C "$work"
# Inspect extracted files before proceeding.
sudo mkdir -p /boot/efi/EFI/APPLE/EMBEDDEDOS
sudo install -m 600 "$work/EFI/APPLE/EMBEDDEDOS/"{combined.memboot,FDRData,version.plist} /boot/efi/EFI/APPLE/EMBEDDEDOS/
sudo sync
# Remove private temporary files; deletion is not guaranteed secure erasure on SSDs.
rm -rf -- "$work"
```

Power off and cold boot; verify 8600. If recovery persists, use section 6 rather than copying random firmware. Restoration from archive has not yet been validated through a fresh install; cold boot of the regenerated files has been validated.

## 8. Touch Bar driver

Use the known-good driver, not a competing T1 stack. ACPI hard-lock workaround is essential on this hardware. Do not install t1bridge alongside it.

```bash
cd ~
git clone https://github.com/AJ-dev-i60/t1-touchbar.git
cd t1-touchbar
git checkout 20d65c7
git log -1 --oneline
sudo ./install.sh --dry-run --no-service
sudo ./install.sh --no-service
dkms status
modinfo apple_ibridge | grep -E 'filename|version|parm'
modinfo apple_touchbar | grep -E 'filename|version|parm'
grep -R 'skip_acpi_power' /etc/modprobe.d/
```

Expected `apple-ib-drv/0.1` installed; config `options apple_ibridge skip_acpi_power=1`. Installer registers `99-ibridge.rules` and modules-load config; live binding may fail if generic HID already owns iBridge. The driver compiled without errors; no extra persistent binding service was needed on Mint (unlike the prior Ubuntu experiment).

```bash
sudo sync
sudo reboot
lsusb -d 05ac:
lsmod | grep -E 'apple_ibridge|apple_touchbar'
cat /sys/module/apple_ibridge/parameters/skip_acpi_power
sudo dmesg | grep -Ei 'skip_acpi_power|apple_ibridge|apple_touchbar'
```

If black screen, use section 5. Verify Escape, Fn, brightness and volume controls. Never set `skip_acpi_power=0`. If no illumination, check USB state first, then module load and HID binding; avoid force-binding blindly. For driver rollback, inspect and use the pinned repository's uninstall script. If boot hangs, temporary GRUB `module_blacklist=apple_ibridge,apple_touchbar` is a proposed recovery option.

## 9. FaceTime HD camera

Once T1 is booted, `uvcvideo` detects iBridge UVC 1.50. No extra webcam driver was required.

```bash
ls -l /dev/video*
sudo apt install -y v4l-utils
v4l2-ctl --list-devices
```

Expected iBridge: FaceTime HD Camera, `/dev/video0`, `/dev/video1`, `/dev/media0`. Actual webcam operation was confirmed. Optional local capture test:

```bash
timeout 15s v4l2-ctl -d /dev/video0 --stream-mmap --stream-count=30 --stream-to=/dev/null
```

If capture fails, check device permissions and competing browser/application streams before touching T1 firmware.

## 10. Internal speakers — CS8409 and exact Ubuntu HWE source

Native driver detects the codec but does not initialise the Apple-specific speaker path adequately. ALSA card number may change across boots; prefer card ID `PCH` when appropriate.

```bash
grep -E 'Codec:|Vendor Id:|Subsystem Id:' /proc/asound/card*/codec*
pactl list short sinks
sudo dmesg | grep -Ei 'cs8409|cs42l|snd_hda|cirrus'
lsmod | grep -E 'snd_hda|cs8409|cs42'
```

Observed CS8409 vendor 0x10138409, subsystem 0x106b3900. Native analog stereo sink existed; PipeWire `SUSPENDED` when idle is normal. Use low software volume for playback; direct ALSA hardware output can bypass volume controls and be extremely loud.

### 10.1 Source identification and failed installer branch

```bash
apt-cache policy linux-source-7.0.0
apt-cache search '^linux-source'
ls -lh /usr/src/
dpkg-query -W -f='${Package}\t${source:Package}\t${source:Version}\n' \
 "linux-image-$(uname -r)" "linux-modules-$(uname -r)"
```

Only 6.8 source package was available. Image source was `linux-signed-hwe-7.0`; modules source was `linux-hwe-7.0`, version `7.0.0-44.44~24.04.1`. **Use modules source, not signed image source or generic kernel.org tarball.** Matching headers alone do not provide private HDA source structures. An ABI mismatch can crash the kernel even when compilation succeeds.

```bash
cd ~
git clone https://github.com/davidjo/snd_hda_macbookpro.git
cd snd_hda_macbookpro
git checkout 1931615
git log -1 --oneline
```

The original session ran `sudo ./install.cirrus.driver.sh -i` before supplying the archive; this failed pre-build and left DKMS `added`, with in-tree module intact. Prefer preparing the exact archive first, then running the installer once on a clean installation. The direct installer may install immediately; create a snapshot first. On an already working machine, install the guard in section 12 instead of rerunning this installer. Do not remove the checked-out repository if `/usr/src/snd_hda_macbookpro-0.1` links to it; inspect `readlink -f` and keep the source stable/private. A root-owned, reviewed source copy is preferable before automating privileged builds.

### 10.2 Exact source archive (tested baseline)

```bash
repo=https://git.launchpad.net/~ubuntu-kernel/ubuntu/+source/linux/+git/noble
tag=Ubuntu-hwe-7.0-7.0.0-44.44_24.04.1
git ls-remote --tags "$repo" "refs/tags/$tag"
mkdir -p ~/kernel-source/noble
cd ~/kernel-source/noble
git init
git remote add origin "$repo"
git fetch --depth=1 origin "refs/tags/$tag:refs/tags/$tag"
set -o pipefail
git archive --format=tar --prefix=linux-source-7.0.0/ "$tag" sound/hda | bzip2 > ~/linux-source-7.0.0.tar.bz2
tar -tjf ~/linux-source-7.0.0.tar.bz2 | grep -E '/(cs8409.c|cs8409.h|generic.h)$'
sudo install -m 644 ~/linux-source-7.0.0.tar.bz2 /usr/src/linux-source-7.0.0.tar.bz2
```

Observed tag object: `47211d39bb0fc1dd09d69ef5a6c67baf0393425a`. Fetch was ~272 MiB. Do not reuse this archive for a different HWE revision. The installer expects this exact archive prefix and path, hence the custom construction.

### 10.3 Build and install

If the initial installation failed and DKMS shows `added`, no need to rerun the installer:

```bash
sudo dkms build -m snd_hda_macbookpro -v 0.1 -k "$(uname -r)"
dkms status
```

If not registered, use the pinned upstream installer with the archive already available (proposed ordering); inspect the resulting status. Baseline build applied CS8409 C/header patches with offsets and fuzz and signed the module without errors. No extra PR patches needed. If build fails, inspect `/var/lib/dkms/snd_hda_macbookpro/0.1/build/make.log`; do not install. For changed kernels, review compatibility patches and source differences before proceeding.

```bash
sudo dkms install -m snd_hda_macbookpro -v 0.1 -k "$(uname -r)"
dkms status
modinfo -n snd_hda_codec_cs8409
sudo depmod -a
sudo update-initramfs -u -k "$(uname -r)"
sudo reboot
```

Expected selected module `/lib/modules/7.0.0-44-generic/updates/dkms/snd-hda-codec-cs8409.ko.zst`, not in-tree driver. Check path before reboot. After reboot:

```bash
sudo dmesg | grep -Ei 'cs8409|cirrus|macbook|apple.*audio'
pactl list short sinks
dkms status
modinfo -n snd_hda_codec_cs8409
```

Logs showed `Primary patch_cs8409 NOT FOUND trying APPLE` followed by Apple-specific input initialisation; this was not fatal. Internal speakers worked. Test Cinnamon Sound at 5–10% volume first. **Avoid direct hardware playback (`hw:`/`plughw:`) which can bypass software volume.**

### 10.4 Rollback

If instability occurs, boot the known-good older kernel from GRUB Advanced options, or use one-time `module_blacklist=snd_hda_codec_cs8409` if the new codec prevents startup. Remove only the affected kernel's audio DKMS build, not all other kernels:

```bash
K=7.0.0-44-generic # change to affected installed kernel
sudo dkms remove -m snd_hda_macbookpro -v 0.1 -k "$K"
sudo depmod -a "$K"
sudo update-initramfs -u -k "$K"
modinfo -k "$K" -n snd_hda_codec_cs8409
```

Expected original in-tree path. If abandoning the module completely, `sudo dkms remove snd_hda_macbookpro/0.1 --all` removes all instances; use only intentionally. Never remove the other two DKMS modules. Recovery commands were not required in the working session.

## 11. Internal microphone — capture stalls

`arecord -d 5` stalled beyond five seconds. PipeWire recording returned a 44-byte WAV (header only). Analog Stereo Duplex active; ALSA and PipeWire capture devices present; two Cinnamon clients attached. No explicit driver timeout logged. Likely stream/driver state issue, precise cause unproven.

```bash
pactl list short sources
arecord -l
wpctl status
pactl list cards | grep -E 'Active Profile:|analog-stereo'
```

Close Cinnamon sound settings and microphone clients, disconnect headphones. Confirmed recovery:

```bash
pactl set-card-profile alsa_card.pci-0000_00_1f.3 off
sleep 2
pactl set-card-profile alsa_card.pci-0000_00_1f.3 output:analog-stereo+input:analog-stereo
timeout -k 2s -s INT 5s pw-record --rate=44100 --channels=2 /tmp/mic-test.wav
ls -lh /tmp/mic-test.wav
pw-play /tmp/mic-test.wav
```

`timeout` can return 124 when it deliberately terminates a recording; judge actual audio samples and audible recording. Successful playback-stop regression test: play music, stop, wait ten seconds, repeat recording and play it back. Also passed after suspend/resume. Do not apply unmerged PR #243 unless the failure becomes reproducible; it is a candidate fix, not proven necessary. If it recurs, check capture pointer and kernel logs; card index may change:

```bash
cat /proc/asound/PCH/pcm0c/sub0/status
sleep 2
cat /proc/asound/PCH/pcm0c/sub0/status
sudo dmesg | grep -Ei 'cs8409|cs_8409|capture|timeout|deadlock|blocked' | tail -80
```

## 12. Future kernel upgrades — proposed guard and manual build workflow

**New engineering work, not yet deployed or tested on this MacBook.** Companion: `mbp-audio-kernel-guard.sh`. It preserves the working module and prevents unattended new audio builds. It intentionally does not hold kernel security updates, modify GRUB or install a newly built module. Keep using the known-good kernel until the new one has been tested. Do not run `apt`/Update Manager concurrently with manual audio builds. Keep the old image, modules and headers; do not autoremove them until validation.

### 12.1 Why a guard is needed

The upstream pre-build script extracts `/usr/src/linux-source-7.0.0.tar.bz2`; the name contains no Ubuntu ABI revision. Reusing the 44 archive for a later 7.0 HWE kernel risks compiling against stale internal structures. DKMS can build automatically on package upgrades. DKMS 3.0.11 upstream implementation treats any nonempty AUTOINSTALL value as enabled, so use **empty string**, not `no`. A second guard sets an impossible kernel regex. The explicit `--directive` override is applied after config files on a single build command. More-specific overrides can supersede the general guard; the helper refuses to proceed if it detects any for this module/version. These mechanisms were checked against upstream DKMS 3.0.11 source, not the live Mint installation.

### 12.2 Install safeguard now

Save the companion shell script alongside this document, read it, then from that directory:

```bash
bash -n mbp-audio-kernel-guard.sh
sudo bash ./mbp-audio-kernel-guard.sh guard
sudo bash ./mbp-audio-kernel-guard.sh status
```

Expected `/etc/dkms/snd_hda_macbookpro-0.1.conf`:

```ini
# Managed by mbp-audio-kernel-guard.sh
AUTOINSTALL=""
BUILD_EXCLUSIVE_KERNEL="^$"
```

This blocks fresh builds for all kernel releases unless explicitly overridden. Existing installed modules are untouched. Do not test by forcing a rebuild of the working driver. Other DKMS modules retain their existing policy. Verify `dkms status` still reports all three installed for 44. If the script refuses because of an existing override, review and reconcile it manually rather than overwriting unknown settings. A kernel update may use stock audio until you explicitly build and install; that is intentional. A security update should be evaluated promptly, not permanently deferred.

### 12.3 Next kernel update

1. Create Timeshift snapshot. Ensure encrypted external EFI backup exists and bootable Mint USB/external keyboard available.
2. Install new kernel and matching headers via Mint's supported update mechanism. Verify package status. Do not reboot into the new kernel yet. Keep the previous kernel installed. A later kernel family or different distro requires manual review; helper only accepts generic HWE 7.0.0 on noble, x86_64, DKMS 3.0.11 and MacBookPro14,3.
3. List installed target versions, and explicitly select the new one (not `uname -r` if still on old kernel).

```bash
ls /lib/modules
K=7.0.0-XX-generic # replace XX with actual installed ABI
sudo bash ./mbp-audio-kernel-guard.sh build "$K"
```

The helper verifies installed modules/headers and matching Ubuntu source package versions, constructs the exact Launchpad tag, fetches and checks the tag object, archives only HDA source, stores hash and provenance in `/var/cache/mbp-audio-hwe/<source-version>/`, backs up the old global archive, replaces it atomically, and explicitly builds for the selected kernel. It leaves the persistent guard closed. No auto-install, no reboot, no forced rebuild. This supports the known HWE 7.0 series only and intentionally rejects unknown versions. It fetches fresh source rather than trusting a same-named archive. The hash records the downloaded artifact, not an independent cryptographic signature of its publisher. The global archive remains pointed at the most recently prepared revision; the closed guard prevents accidental normal reuse. Never bypass it manually against a different kernel. Keep DKMS source checkout stable and reviewed.

4. Review the build log and provenance. Stop if unexpected patch fuzz, errors or compatibility concerns. The exact source is necessary but does not guarantee patch correctness. The script refuses targets already built or installed (no `--force`); investigate old target builds and remove only that target if a fresh build is needed.
5. After reviewing successful `built` status, explicitly install and verify:

```bash
sudo dkms install -m snd_hda_macbookpro -v 0.1 -k "$K"
sudo depmod -a "$K"
modinfo -k "$K" -n snd_hda_codec_cs8409
modinfo -k "$K" -F vermagic snd_hda_codec_cs8409
dkms status
sudo update-initramfs -u -k "$K"
```

Expect target `updates/dkms` module, target vermagic, and Touch Bar/ACPI DKMS installed for the target as well. If missing, investigate before reboot. Standard DKMS install of an already-built module should not require reopening the build guard; if local behavior differs, stop and inspect rather than disabling it globally.

6. Boot new kernel via GRUB, verify `uname -r`, test checklist section 13. Roll back via GRUB to 44 if any issue; keep that kernel until acceptance passes. Restore stock audio for the failed kernel using section 10.4. If the guard is no longer desired, removing only its override file restores upstream policy; **do not do that while a stale global archive exists.**

### 12.4 Maintenance limitations

- The helper is deliberately manual. It does not patch upstream, guarantee runtime ABI safety, or certify future kernel versions. Syntax and isolated logic were checked; real DKMS and kernel tests require the MacBook.
- No blind kernel hold: skip unattended audio rebuild, then assess kernel upgrades and security fixes promptly. A new kernel can boot with stock audio and may lack speakers until validated.
- Consider a root-owned reviewed source tree and an upstream version-aware pre-build patch when mature. Do not add a network-fetching privileged automatic hook until its failure behavior and update lifecycle are validated.
- Do not use a generic kernel.org tree as a fallback for HWE. No exact Ubuntu tag or matching headers means stop.

## 13. Final acceptance and recovery

| Test | Result 16 Dec 2026 |
|---|---|
| Headphones and automatic speaker switching (post-driver) | NOT TESTED |
| Touch Bar Escape and Fn | PASS |
| Touch Bar brightness and volume | PASS |
| 5 GHz Wi-Fi without Ethernet | PASS |
| Bluetooth pairing | PASS |
| Suspend and resume | PASS |
| Speakers and microphone after resume | PASS |
| Full shutdown and cold boot | PASS |
| T1 persistence after cold boot | PASS |
| Cinnamon startup after cold boot | PASS |
| External firmware backup | PASS |
| Final Timeshift snapshot | PASS |

After future upgrades, rerun these plus 2.4 GHz association, webcam, audio capture after playback, repeated cold boots, temperatures and fan monitoring. Remaining debt: headphone switching, thermal management (`thermald` found no zones; fan RPM unavailable in inxi), Bluetooth missing BCM.hcd warning, masked usbmuxd, LightDM delay rather than exact readiness dependency, microphone state issue if recurrent. No evidence currently warrants touching these working subsystems blindly.

Recovery priorities: Ctrl+Alt+F3 and restart LightDM for graphical black screen; old kernel in GRUB for kernel regressions; boot live USB if neither works. For live repair, identify partitions with `lsblk -f` before mounting. The known layout was p2 root/p1 EFI, but verify every time. Proposed chroot setup:

```bash
sudo mount /dev/nvme0n1p2 /mnt
sudo mount /dev/nvme0n1p1 /mnt/boot/efi
for d in dev proc sys run; do sudo mount --rbind "/$d" "/mnt/$d"; sudo mount --make-rslave "/mnt/$d"; done
sudo chroot /mnt
# Repair only the affected config/module; use explicit installed kernel, not uname -r.
# Exit chroot, then unmount recursively before reboot.
exit
sudo umount -R /mnt
```

Do not format or reinstall solely for a black screen. External firmware backup is more important than a snapshot for a full disk wipe. Do not publish FDR data, AP tickets, machine MAC addresses, serial numbers or private logs.

## 14. References and provenance

Primary evidence: terminal logs and functional results supplied during the 15–16 December 2026 installation. Upstream resources for future verification:

- [Linux Mint download](https://linuxmint.com/download.php)
- [Broadcom NVRAM example](https://gist.github.com/MikeRatcliffe/9614c16a8ea09731a9d5e91685bd8c80)
- [t1-revive pinned recovery source](https://github.com/niconistal/t1-revive/tree/eb70a63)
- [Touch Bar pinned source](https://github.com/AJ-dev-i60/t1-touchbar/tree/20d65c7)
- [CS8409 pinned driver](https://github.com/davidjo/snd_hda_macbookpro/tree/1931615)
- [Ubuntu noble kernel repository](https://git.launchpad.net/~ubuntu-kernel/ubuntu/+source/linux/+git/noble)
- [HWE matching-source PR #223](https://github.com/davidjo/snd_hda_macbookpro/pull/223), [ABI issue #205](https://github.com/davidjo/snd_hda_macbookpro/issues/205), [7.0 compatibility PR #230](https://github.com/davidjo/snd_hda_macbookpro/pull/230), [microphone PR #243](https://github.com/davidjo/snd_hda_macbookpro/pull/243)
- [DKMS v3.0.11 implementation](https://github.com/dkms-project/dkms/blob/v3.0.11/dkms.in)

No unmerged patches were installed in the known-good baseline. References are for troubleshooting, not an instruction to apply their changes indiscriminately.
