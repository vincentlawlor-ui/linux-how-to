# MacBook Pro 2017: T1 firmware and Touch Bar recovery on Ubuntu

**A reproducible, Linux-only recovery runbook**  
Revision 1.0 | Successful recovery: 15 December 2026

## 1. Scope and outcome

This guide records a successful recovery of the Touch Bar on a 15-inch 2017 Intel MacBook Pro after macOS had been removed and Ubuntu installed. It separates the recommended clean path from the troubleshooting branches encountered during the actual recovery. It assumes working internet connectivity; Broadcom Wi-Fi driver and NVRAM troubleshooting are deliberately excluded. Firmware download failures are retained because they can occur even with functioning networking.

| Item | Tested configuration |
| --- | --- |
| Hardware | MacBookPro14,3 (A1707, 15-inch, 2017) |
| Processor / controller | Intel Core i7 / Apple T1 (not T2) |
| OS | Ubuntu 26.04 LTS |
| Kernel | `7.0.0-48-generic` at recovery and final verification |
| Disk | Linux-only, 1 GiB FAT EFI system partition, ext4 root |
| Firmware recovery | `niconistal/t1-revive`, v0.1.5, commit `eb70a63` |
| Final driver | `AJ-dev-i60/t1-touchbar`, commit `20d65c7`, DKMS `apple-ib-drv/0.1` |
| Result | T1 operational, firmware survived cold boot, Touch Bar illuminated and Esc worked |

No macOS installation, external Mac, OS reinstallation or distribution change was required. The actual firmware regeneration took 4 min 41 s, excluding preparation and troubleshooting. Function keys, other controls, webcam, suspend/resume and future kernel upgrades were not independently confirmed in the session.

> **Warning:** This is not a generic MacBook or T2Linux guide. Firmware regeneration changes data inside the T1 and writes personalised files to the EFI system partition (ESP). It is not completely reversible. The community recovery utility's Ubuntu support is not official for the tested version. Back up your data, review the pinned source code, and do not proceed on a different model merely because it has a Touch Bar.

## 2. Decision tree

```mermaid
flowchart TD
    A[Identify model, USB device and ESP] --> B{T1 MacBookPro14,3?}
    B -->|No| X[Use model-specific guidance]
    B -->|Yes| C{USB and firmware state}
    C -->|8600 and firmware present| H[Skip regeneration]
    C -->|1281 and firmware missing| D{Own known-good firmware backup?}
    C -->|1281 and firmware present| E[Cold boot and inspect ESP; issue 7 if persistent]
    C -->|Neither or ambiguous| F[Check USB, actual Apple ESP and hardware]
    C -->|8600 but files missing| G[Investigate persistence before reset]
    D -->|Yes| J[Restore own files and cold boot]
    D -->|No| K[Backup, prepare dependencies and isolate drivers]
    K --> L[Build and preflight t1-revive]
    L -->|Real blocker| K
    L -->|Only Ubuntu package warning| M[Obtain and verify Apple firmware]
    M -->|Download fails| N[Native curl, IPv4 HTTP 1.1, retry or another host]
    N --> M
    M -->|Verified| O[Regenerate: provision, personalize, boot, stage]
    O -->|Fails| P[Record failed step; consult recovery troubleshooting]
    O -->|Success| Q[Backup personalised firmware and cold boot]
    J --> Q
    Q -->|1281| E
    Q -->|8600| H
    H --> R[Remove incompatible stack; install patched driver]
    R --> S{Safety parameter and input verified?}
    S -->|No| T[Diagnose modules, rules, DKMS or binding]
    S -->|Yes| U[Working Touch Bar; test remaining functions]
```

If Mermaid is unsupported by your Markdown viewer, the following sections describe every branch in plain text.

## 3. Identify the machine and the failure

```bash
cat /sys/class/dmi/id/product_name
uname -r
lsb_release -ds
lsusb -d 05ac:
lsblk -o NAME,SIZE,FSTYPE,PARTLABEL,MOUNTPOINTS
findmnt /boot/efi
sudo ls -lahR /boot/efi/EFI/APPLE/
```

The observed initial state was:

```text
MacBookPro14,3
05ac:1281 Apple, Inc. Apple Mobile Device [Recovery Mode]
nvme0n1p1  1G     vfat  /boot/efi
nvme0n1p2  464.9G ext4  /
```

`EFI/APPLE/` existed but contained only an empty `CACHES/` directory. The absence of `EMBEDDEDOS` together with recovery-mode USB enumeration strongly indicated missing T1 boot firmware. Disconnect external iPhones/iPads before interpreting USB IDs.

| USB result | EFI/APPLE/EMBEDDEDOS | Action |
| --- | --- | --- |
| `05ac:1281` | Missing | Recover from your own backup if available; otherwise follow the full regeneration path. |
| `05ac:8600` | Present | T1 is running; skip regeneration and diagnose/install the driver. |
| `05ac:1281` | Present | Try a full shutdown and power-on. Verify the files and correct ESP; see issue #7 if unresolved. |
| `05ac:8600` | Missing | Running state alone does not establish persistence. Locate the real Apple ESP and investigate before resetting. |
| Neither ID | Any | Try a complete power cycle and inspect USB/kernel logs; hardware/firmware diagnosis is required if still absent. |

On a dual-boot system, Apple's firmware may be on a different ESP. The Linux-only layout above was the tested case. Do not mount, format or overwrite a guessed partition. If the machine is T2 or Apple Silicon, stop and use the relevant hardware-specific project instead.

## 4. Preparation and backups

Connect mains power; disable automatic suspend temporarily; keep an external keyboard available; disconnect other Apple USB devices. Ensure important files are backed up independently of the internal SSD. Review the [t1-revive repository and cautions](https://github.com/niconistal/t1-revive) before doing any firmware work.

### 4.1 Back up the current EFI partition

First confirm that `/boot/efi` is actually the mounted ESP. On the tested machine it was `/dev/nvme0n1p1`.

```bash
findmnt /boot/efi
(umask 077; sudo tar -czf - -C /boot/efi . > "$HOME/efi-backup.tar.gz")
ls -lh ~/efi-backup.tar.gz
tar -tzf ~/efi-backup.tar.gz | head -40
(cd "$HOME" && sha256sum efi-backup.tar.gz > efi-backup.tar.gz.sha256)
```

Copy the archive and checksum to external storage. The actual initial backup was about 3 MB. This protects the bootloader files but does not reverse internal T1 firmware writes. These commands use a private user-owned archive; they are an equivalent, tightened form of the original backup commands.

### 4.2 Install Ubuntu prerequisites

```bash
sudo apt update
sudo apt install build-essential git dkms linux-headers-$(uname -r) \
    autoconf automake libtool pkgconf patch \
    libzip-dev libusb-1.0-0-dev libssl-dev \
    libcurl4-openssl-dev zlib1g-dev libreadline-dev \
    acpi-call-dkms curl
sudo modprobe acpi_call
ls -l /proc/acpi/call
```

The last file must exist for the T1-only ACPI reset. If not, check `dkms status`, the kernel headers and the `modprobe` error. Resolve kernel/module signing issues, if any, before continuing. Do not substitute arbitrary ACPI methods.

### 4.3 Use native curl, not the Snap version

```bash
command -v curl
sudo which curl
curl --version
```

Both paths should be `/usr/bin/curl`. If Snap curl takes precedence, install the APT package first and remove the Snap if you do not need it:

```bash
sudo apt install curl
sudo snap remove curl
hash -r
```

The actual session used APT curl 8.18.0. Native curl is recommended from the start to avoid the Snap write restriction that interrupted the first download attempt.

## 5. Prevent usbmuxd from claiming iBridge

Ubuntu's packaged Apple mobile device rules may match the T1 as well as iPhones. During enumeration they can change its USB configuration and trigger the system `usbmuxd`, competing with the recovery or Touch Bar driver.

Inspect the rule before altering it:

```bash
cat /lib/udev/rules.d/39-usbmuxd.rules
```

The tested Ubuntu rule included the literal alternative `|5ac/8600/*` inside the `ENV{PRODUCT}` match. For that exact layout, create a local override instead of editing the packaged file. If an override already exists, back it up separately and merge deliberately rather than overwriting it.

```bash
sudo sed 's#|5ac/8600/\*##g' /lib/udev/rules.d/39-usbmuxd.rules \
  | sudo tee /etc/udev/rules.d/39-usbmuxd.rules >/dev/null

grep -in '8600' /etc/udev/rules.d/39-usbmuxd.rules
sudo udevadm control --reload
sudo systemctl mask --now usbmuxd.service
systemctl status usbmuxd.service --no-pager
```

Expected: no `8600` match and no active system daemon. If the installed rule uses a different syntax, adapt the override to exclude only iBridge, retaining normal iPhone matches. If there is no system service installed, no masking is needed; verify no competing daemon is running. Avoid comments mentioning iBridge or its product ID in the override because the v0.1.5 legacy-stack check may mistake them for an active rule. See the [Ubuntu recovery guide](https://github.com/m-mardani/macbook-pro-2017-ubuntu-touchbar-audio/blob/main/docs/04-touch-bar.md) for that particular false positive.

The recovery uses a patched private `usbmuxd`. The final working session retained the override and mask; see section 13 for optional normal iPhone service restoration.

## 6. Build the recovery tool

Build as your ordinary user, not root. These versions are intentionally pinned to the successful recovery rather than whatever happens to be on the default branch.

```bash
mkdir -p ~/src
cd ~/src
git clone https://github.com/niconistal/t1-revive.git
cd t1-revive
git checkout eb70a63
git rev-parse HEAD
bash build.sh
```

If the repository already exists, inspect `git status` and use the existing checkout; do not overwrite local changes. Record the full commit hash for future reproducibility.

The build compiles a private stack into `~/src/t1-revive/prefix`:

| Component | Source revision observed |
| --- | --- |
| libplist | `32428abacb90` |
| libimobiledevice-glue | `da770a7687f3` |
| libtatsu | `60a39f36d719` |
| libirecovery | `95dec3aa25b1` (patched) |
| libusbmuxd | `93eb168bf6b0` |
| libimobiledevice | `fa0f79190142` |
| usbmuxd | `3ded00c9985a` (patched) |
| idevicerestore | `540c352c4c44` (patched) |

The build summary should show working `idevicerestore`, `irecovery`, `plistutil` and `usbmuxd` binaries. If a build fails, inspect the named component log in `vendor/build/`, fix the dependency or source problem and rebuild. Do not replace the patched binaries with ordinary distribution versions.

## 7. Preflight and conflicting drivers

```bash
cd ~/src/t1-revive
sudo bin/t1-revive preflight
```

On this Ubuntu version an automatic package-check failure is expected because the tool implements those checks only for Arch-based systems. The kernel headers, loaded `acpi_call`, firmware servers, toolchain, writable ESP, T1 recovery state, reset method and service/driver checks must all be satisfactory. A nonzero preflight status is therefore possible even with no other failures.

The first real preflight returned `23 ok, 2 problems`: the expected Ubuntu package warning plus an older Touch Bar stack. The installed legacy package was `mbp-t1-touchbar/0.3`.

### 7.1 If no legacy stack is present

Skip section 7.2. Do not install any Touch Bar driver until firmware recovery is complete. If an otherwise clean preflight reports the local usbmuxd rule as a legacy stack, inspect its contents for the false-positive comment described in section 5. Do not ignore a genuine active binding rule.

### 7.2 If the old mbp-t1-touchbar stack is present (actual branch)

Inventory the active modules, DKMS entries, rules and services:

```bash
dkms status
lsmod | grep -Ei 'apple_ibridge|apple_touchbar|apple_ib|appletb'
sudo grep -rilE '8600|ibridge|touchbar' \
    /etc/udev/rules.d/ /etc/modprobe.d/ /etc/modules-load.d/
systemctl list-unit-files | grep -Ei 'touchbar|ibridge|t1bridge'
sudo grep -rilE 'apple_ibridge|apple_ib_tb|apple_ib_als|appletb' \
    /etc/systemd/system/ /usr/lib/systemd/system/ 2>/dev/null
```

The actual installation had `apple_ibridge`, `apple_ib_tb`, `apple_ib_als`, two configuration files, a udev rule and the enabled `mbp-t1-touchbar-bind.service`. The unit search by contents returned nothing, so the unit-name search was important.

Stop and disable the service; preserve its configuration:

```bash
sudo mkdir -p /root/t1-touchbar-disabled
sudo systemctl disable --now mbp-t1-touchbar-bind.service
sudo systemctl mask mbp-t1-touchbar-bind.service
systemctl is-enabled mbp-t1-touchbar-bind.service
```

If masking fails because a real unit file occupies `/etc/systemd/system/mbp-t1-touchbar-bind.service`, inspect it with `systemctl cat` and move that file to the backup directory before reloading and masking:

```bash
sudo mv /etc/systemd/system/mbp-t1-touchbar-bind.service \
    /root/t1-touchbar-disabled/
sudo systemctl daemon-reload
sudo systemctl mask mbp-t1-touchbar-bind.service
```

Move the old rule and automatic module-loading file, if present (only once):

```bash
sudo mv /etc/udev/rules.d/99-mbp-t1-touchbar.rules \
    /root/t1-touchbar-disabled/
sudo mv /etc/modules-load.d/mbp-t1-touchbar.conf \
    /root/t1-touchbar-disabled/
```

Temporarily uninstall its modules for the running kernel, retaining the registered DKMS source:

```bash
sudo dkms uninstall -m mbp-t1-touchbar -v 0.3 -k "$(uname -r)"
sudo tee /etc/modprobe.d/t1-recovery-blacklist.conf >/dev/null <<'BLACKLIST'
blacklist apple_ibridge
blacklist apple_ib_tb
blacklist apple_ib_als
blacklist apple_touchbar
blacklist appletb
BLACKLIST
sudo udevadm control --reload
sudo update-initramfs -u -k "$(uname -r)"
sudo reboot
```

After reboot:

```bash
sudo modprobe acpi_call
lsmod | grep -Ei 'apple_ibridge|apple_ib_tb|apple_ib_als|apple_touchbar|appletb'
cd ~/src/t1-revive
sudo bin/t1-revive preflight
```

The module search should print nothing. The actual result was `24 ok, 1 problems`, with only Ubuntu package validation unsupported. No firmware changes had yet occurred.

For other driver stacks, identify their actual services, binding scripts, modules and rules first; do not copy the above package names blindly. A blacklist alone is insufficient for services that load modules explicitly. A competing stack can allow USB enumeration at `8600` but then wedge the boot phase ([issue #10](https://github.com/niconistal/t1-revive/issues/10)).

## 8. Obtain and verify the firmware package

The utility normally downloads the package itself. For the tested recovery, manually downloading it first is the more predictable path, as it avoids repeating the two download failures that occurred before regeneration.

```bash
mkdir -p ~/t1-firmware
cd ~/t1-firmware
curl -4 --http1.1 -fL \
    --retry 5 --retry-delay 3 \
    'https://swcdn.apple.com/content/downloads/22/59/001-72525-A_7H83CSQW4K/p9dd3a0vdtdssud9qlxd4i73pn389rxugu/EmbeddedOSFirmware.pkg' \
    -o EmbeddedOSFirmware.pkg
```

| Expected package property | Value |
| --- | --- |
| Size | 59,314,427 bytes (56.56 MiB) |
| SHA-256 | `0c97ab746ec635b34b1bdea4e4722cd0173443e2ba6ede54cc6af3b5e220d230` |
| EmbeddedOS build | `14Y901` |
| Hardware board | `x619ap`, `iBridge1,1` |

```bash
stat -c '%s bytes' EmbeddedOSFirmware.pkg
echo '0c97ab746ec635b34b1bdea4e4722cd0173443e2ba6ede54cc6af3b5e220d230  EmbeddedOSFirmware.pkg' | sha256sum -c
```

Expected: `59314427 bytes` and `EmbeddedOSFirmware.pkg: OK`. Stop on any mismatch. The tool also verifies the supplied package and extracted bundle. Do not disable checksum or TLS validation or substitute another firmware build.

### Download failure branches

| Symptom | Interpretation and next step |
| --- | --- |
| `curl: (23) ... ERROR on write` and Snap warning | Local write failure; verify native curl and destination permissions/free space. The first automatic attempt failed this way. |
| `curl: (56) Recv failure: Connection reset by peer` | Transport failure, not proof of withdrawal. The second automatic attempt failed this way even with native curl. The manual command above succeeded. |
| Persistent reset or timeout | Retry from a different trusted connection or download on another computer and transfer the file. Verify it on the target machine. |
| HTTP 404/410 or persistent unavailable URL | Consult the pinned project's `docs/firmware.md`; obtain the exact matching package from a trustworthy source or seek upstream guidance. Do not use a random replacement. |
| Checksum failure | Stop; discard the invalid download and reacquire. |

Forcing IPv4 and HTTP/1.1 worked in this session, but the precise reason for the earlier reset was not determined. The preflight must also reach Apple's signing servers; possession of the package alone does not guarantee regeneration will remain possible.

## 9. Regenerate the T1 firmware

Proceed only when the model, starting USB state, EFI backup, dependencies and preflight checks are satisfactory. The Ubuntu package-check limitation is the only expected unresolved check. Keep the charger connected and do not suspend, unplug or interrupt the machine during a restore.

```bash
cd ~/src/t1-revive
sudo bin/t1-revive \
    --firmware "$HOME/t1-firmware/EmbeddedOSFirmware.pkg" \
    regenerate
```

If the automatic download works, the alternative is `sudo bin/t1-revive regenerate`. Do not run both after a successful recovery.

Read the proposed actions. Confirm the first prompt only if the preflight is satisfactory. The tool asks again before writing the ESP files. The first confirmation authorises the internal T1 restore; declining the later ESP write does **not** undo the preceding firmware changes.

### 9.1 What happens during recovery

| Step | Purpose | Actual duration |
| --- | --- | ---: |
| Provision | Restore firmware and obtain device-specific FDR data | 118 s |
| Reset-1 | Return T1 to recovery using its ACPI FRST method | 15 s |
| Personalize | Capture the signed boot image and ticket for this T1 | 89 s |
| Reset-2 | Return T1 to recovery again | 15 s |
| Boot | Replay the boot image and check iBridge stability | 42 s |
| Stage | Write and verify all three files on the ESP after confirmation | 1 s |
| Handover | Skip because the optional t1bridge driver is not installed | 1 s |
| **Total** | **Successful actual run** | **281 s** |

Useful checkpoints from the real output:

```text
firmware bundle verified: 31 files
idevicerestore exit: 0
Restore Finished: yes
FDRData: 152814 bytes mode 600
FDR replay matches the provisioned store byte-for-byte: yes
PERSONALIZE: all artefacts captured.
BOOT: 05ac:8600 stable for 30 s and no fallback to recovery.
```

The tool reported an image of 30,667,296 bytes, slightly different from its reference size of 30,667,180 bytes. It explicitly continued and successfully booted and verified the image. This is not a reason to bypass a failed package checksum, signing check or actual boot verification. Device-personalised artefacts need not match another machine's sizes exactly.

The boot dispatch exit code alone is not proof of success. Look for actual USB enumeration and the tool's boot verdict. A Touch Bar that remains dark at this point may simply be missing its Linux driver.

### 9.2 Stage the EFI files

Read the dry-run preview. It should target the verified ESP's `EFI/APPLE/EMBEDDEDOS` directory and the three expected firmware files, rather than the Ubuntu bootloader. If the preview is appropriate and the T1 boot checks passed, confirm the second prompt.

The actual output was:

```text
combined.memboot verified
FDRData verified
version.plist verified
STAGED. The T1 boots from the ESP on the next power-on.
regenerate complete. T1: 8600
```

The tool's statement about the next power-on is an expectation that still needs testing. The skipped handover is normal for this procedure; we use the patched `apple-ib-drv` stack instead of `t1bridge`.

### 9.3 If regeneration stops partway through

Do not start a parallel recovery, interrupt a running flash or blindly rerun the entire procedure. Save the error and the failed step, and consult the pinned project's troubleshooting documentation. Redact chip IDs, serial numbers, tickets and other device-specific information before sharing logs.

The documented recovery method after a failed T1 step is a complete power-off, wait approximately 20–30 seconds, power on, resolve the underlying failure and resume from the appropriate named step, preserving the recovery state. For example, with the verified local package:

```bash
cd ~/src/t1-revive
sudo bin/t1-revive \
    --firmware "$HOME/t1-firmware/EmbeddedOSFirmware.pkg" \
    regenerate --from STEP
```

Replace `STEP` with the actual appropriate recovery stage (`provision`, `reset-1`, `personalize`, `reset-2`, `boot`, `stage`, or `handover`); do not type it literally. Consult the tool's help and troubleshooting guidance for prerequisites for that stage. This resume branch was documented upstream but was not needed in the successful regeneration.

| Failure point | Next action |
| --- | --- |
| Download/preflight | Fix the download, dependencies, service or driver blocker. No flash had begun in our two failed download attempts. |
| Provision/personalize | Record restore error; check Apple server connectivity, private USB muxer, device detection and saved artefacts. Do not invent signing tickets or substitute FDR data. |
| ACPI reset | Check `/proc/acpi/call`, the supported model and the discovered reset method. Do not try arbitrary ACPI power calls. |
| Boot reaches `8600` then hangs or drops back to `1281` | Recheck competing modules, explicit load services and udev rules; see issue #10. |
| Stage/write fails | Check the actual ESP, free space, mount state and existing files. Preserve generated artefacts; do not format the ESP. |
| Apple no longer signs required firmware | Seek upstream assistance, use a previously saved same-device firmware set if available, or investigate macOS-based recovery. There is no verified bypass in this guide. |

## 10. Verify and preserve the recovered firmware

```bash
lsusb -d 05ac:
sudo ls -lh /boot/efi/EFI/APPLE/EMBEDDEDOS/
```

Expected USB state: `05ac:8600 Apple, Inc. iBridge`.

The generated files on the tested machine were:

| File | Size (bytes) |
| --- | ---: |
| `combined.memboot` | 30,667,296 |
| `FDRData` | 152,814 |
| `version.plist` | 517 |

Create a private backup immediately, while all three files are present:

```bash
(umask 077; sudo tar -czf - -C /boot/efi EFI/APPLE \
    > "$HOME/t1-firmware-restored.tar.gz")
cd ~
sha256sum t1-firmware-restored.tar.gz \
    > t1-firmware-restored.tar.gz.sha256
tar -tzf t1-firmware-restored.tar.gz
```

Copy the archive and checksum to external storage. Keep the archive private. Do not upload the firmware set, FDR data, signing ticket or `/var/lib/t1-revive/private` to a public repository. The archive is specific to the T1 that generated it.

### 10.1 Test persistence without a Touch Bar driver

This intentionally tests the firmware separately from the Linux driver and was the approach taken in the actual recovery:

```bash
sync
sudo poweroff
```

Wait 30 seconds, then power on and log in. Run:

```bash
lsusb -d 05ac:
```

The actual result after the cold boot was:

```text
Bus 001 Device 002: ID 05ac:8600 Apple, Inc. iBridge
```

- If `8600` appears, firmware persistence is confirmed for this boot; proceed to the driver.
- If `1281` appears, inspect the staged files, mount location and sizes. A verified file set can still fail to load at cold boot on some machines. See [t1-revive issue #7](https://github.com/niconistal/t1-revive/issues/7). Do not assume reinstalling drivers or immediately repeating the flash will solve this.
- If neither appears, investigate hardware enumeration before proceeding.

## 11. Install the patched Touch Bar driver

### 11.1 Why we rejected the original driver

After the firmware cold-boot test, the original `mbp-t1-touchbar/0.3` modules were temporarily reinstalled with:

```bash
sudo dkms install -m mbp-t1-touchbar -v 0.3 -k "$(uname -r)"
```

They were **not** activated. This was an investigative detour, not a required step for future clean installations.

The following diagnostic checks revealed a safety concern:

```bash
modinfo -p apple_ibridge
modinfo -p apple_ib_tb
cat /etc/modprobe.d/mbp-t1-touchbar.conf
sudo grep -nE 'SOCW|skip_acpi_power|acpi_execute_simple_method' \
    /usr/src/mbp-t1-touchbar-0.3/apple-ibridge.c
```

`modinfo -p apple_ibridge` returned nothing. The source contained `SOCW(1)` and `SOCW(0)` ACPI calls during initialisation and power transitions, but exposed no apparent `skip_acpi_power` option. The old configuration's comments also disagreed with the module's actual `fnmode` parameter descriptions. A hard freeze associated with the ACPI power-on call is documented for these models. We chose the fork that explicitly skips it.

If the old package is registered with DKMS, remove it before installing its replacement. This applies even if it is only built and not currently loaded. Check `dkms status` first. Do not run these commands on a clean system with no such package.

```bash
sudo dkms remove -m mbp-t1-touchbar -v 0.3 --all
sudo mkdir -p /root/t1-touchbar-disabled
sudo mv /etc/modprobe.d/mbp-t1-touchbar.conf \
    /root/t1-touchbar-disabled/mbp-t1-touchbar.modprobe.conf
dkms status
```

Move the old configuration only if it exists. Leave its old binding service masked and its old udev and automatic module-loading configurations disabled. If you had installed it through a distribution package, check that the package manager will not reinstall its rules and modules automatically. Do not run both stacks concurrently.

### 11.2 Install the known working fork

This is the actual final driver path. If the firmware was already intact and `8600` was present initially, this is also the driver-only route after checking for conflicting legacy installations and applying the relevant usbmuxd override in section 5.

```bash
cd ~/src
git clone https://github.com/AJ-dev-i60/t1-touchbar.git
cd t1-touchbar
git checkout 20d65c7
git rev-parse HEAD
sudo ./install.sh --dry-run --no-service
```

Read the preview and review the pinned source. When satisfied:

```bash
sudo ./install.sh --no-service
```

The `--no-service` option avoids the installer's explicit live activation step; it is not a guarantee against every possible automatic device-binding event. The installer writes its safety option before installing the modules. In the actual recovery we also kept the temporary recovery blacklist until after verification. The installer sets up DKMS and persistent boot-time configuration.

### 11.3 Verify the safety option before enabling normal loading

```bash
modinfo -p apple_ibridge
cat /etc/modprobe.d/apple-touchbar.conf
dkms status
```

Required configuration:

```ini
options apple_ibridge skip_acpi_power=1
```

The module must expose the `skip_acpi_power` option and DKMS must show the correct module built for the running kernel:

```text
apple-ib-drv/0.1, 7.0.0-48-generic, x86_64: installed
```

Do **not** set `skip_acpi_power=0`. Stop if the parameter or configuration is missing; inspect the source, module location (`modinfo -n apple_ibridge`) and DKMS results. A kernel build failure must be fixed before activation.

### 11.4 Remove the temporary blacklist and reboot

Only remove the blacklist created specifically for this recovery, and only after the patched driver's safety option is verified. Skip the `rm` command if you never created that file.

```bash
sudo rm /etc/modprobe.d/t1-recovery-blacklist.conf
sudo update-initramfs -u -k "$(uname -r)"
sudo udevadm control --reload
sudo reboot
```

Do not re-enable the old driver service. The new driver's own boot-time module-loading configuration and udev rule replace it.

## 12. Final verification and acceptance tests

```bash
lsusb -d 05ac:
lsmod | grep -E 'apple_ibridge|apple_touchbar'
sudo dmesg | grep -i skip_acpi_power
sudo dmesg | grep -iE 'apple-touchbar.*input:'
dkms status
```

The final observed evidence:

```text
Bus 001 Device 002: ID 05ac:8600 Apple, Inc. iBridge
apple_touchbar         36864  0
apple_ibridge          20480  0
apple-ibridge APP7777:00: skip_acpi_power: NOT running ASOC.SOCW(1) power-on
apple-touchbar 0003:1D6B:0301.0002: input: USB HID v0.00 Keyboard [iBridge Virtual HID ...]
```

The Touch Bar was illuminated and Esc worked. This establishes that the recovered T1 and patched Linux keyboard driver both functioned on the tested machine.

### 12.1 Hardware test checklist

- [x] Firmware survives a full power-off before driver installation.
- [x] iBridge enumerates as `05ac:8600` after driver installation and reboot.
- [x] Patched Touch Bar and iBridge modules load.
- [x] ACPI freeze protection appears in kernel log.
- [x] Virtual HID keyboard registers.
- [x] Touch Bar lights up.
- [x] Escape key works.
- [ ] Physical Fn key switches to F1–F12; test in an application such as IntelliJ.
- [ ] Volume and mute, screen brightness, keyboard backlight and media controls work.
- [ ] FaceTime webcam functions in an application.
- [ ] Ambient light sensor, if required.
- [ ] Suspend/resume (save work before testing).
- [ ] Complete power-off and restart with the final driver active.
- [ ] Driver rebuilds and functions after a future kernel upgrade.

Unchecked items are not failures; they were simply not established by the final session. Touch ID was not attempted and is not part of this driver procedure.

### 12.2 If the Touch Bar is still dark

Start with read-only checks:

```bash
lsusb -d 05ac:
dkms status
modinfo -n apple_ibridge
lsmod | grep -Ei 'apple_ibridge|apple_touchbar|apple_ib_tb|apple_ib_als'
sudo journalctl -k -b | grep -iE 'ibridge|touchbar|SOCW|05ac|dkms'
systemctl status usbmuxd.service --no-pager
sudo ls -l /etc/udev/rules.d/99-ibridge.rules
sudo cat /etc/modules-load.d/apple-touchbar.conf
```

| Observation | Action |
| --- | --- |
| `1281` rather than `8600` | Return to firmware/ESP diagnosis; do not reinstall the driver repeatedly. |
| `8600` but DKMS absent for running kernel | Install matching headers, inspect DKMS build errors and build/install the pinned module for that kernel. |
| DKMS installed but modules absent | Check leftover recovery blacklist, boot configuration, kernel logs and module signing. |
| Modules loaded but no virtual HID input | Check competing binding rules/services and generic HID binding; follow the pinned driver troubleshooting guide. A reboot after installation may be necessary. |
| Bar lights but Fn behaves incorrectly | Inspect keyboard remappers and actual driver behaviour; the old fork's `fnmode` settings are not automatically transferable. |
| Freeze or failure during suspend | Reboot only after the machine has stopped responding; verify the safety parameter, consult driver issues, and disable the driver if necessary. Suspend was not tested in this session. |

## 13. Post-recovery housekeeping and maintenance

### 13.1 Normal iPhone USB functionality

The working configuration retained both the iBridge exclusion in `/etc/udev/rules.d/39-usbmuxd.rules` and the masked system `usbmuxd.service`. This is fine for the tested Touch Bar but may stop ordinary iPhone USB communication.

If normal iPhone support is needed, upstream Ubuntu instructions unmask the daemon while keeping the exclusion rule:

```bash
grep -in '8600' /etc/udev/rules.d/39-usbmuxd.rules
sudo udevadm control --reload
sudo systemctl unmask usbmuxd.service
```

Only unmask when satisfied that the local rule still excludes iBridge. The service is normally activated by udev when an eligible device appears; it need not be started manually just for the Touch Bar. This optional change was not verified in the final recovery session. Test phone communication and the Touch Bar independently; mask the service again if it causes interference.

Do not unmask the old `mbp-t1-touchbar-bind.service`. After Ubuntu updates, review the override against the current packaged rule so it does not inadvertently hide unrelated new device support.

### 13.2 Keep these files off the MacBook

| File | Purpose |
| --- | --- |
| `efi-backup.tar.gz` and checksum | Original EFI boot files, before regeneration |
| `t1-firmware-restored.tar.gz` and checksum | **Most important:** recovered device-specific firmware |
| `t1-firmware/EmbeddedOSFirmware.pkg` | Original Apple distribution package, verified SHA-256 |
| This guide and the source commit hashes | Repeatable recovery and installation instructions |

The generic Apple package is not a substitute for the personalised backup. Keep at least one external copy and verify the checksums periodically.

### 13.3 Future kernel upgrades

DKMS should rebuild the driver, but compatibility with later kernels is not guaranteed. Before removing a known-working kernel, inspect DKMS status and retain the working kernel as a fallback. After each upgrade, repeat the USB, module, safety-parameter and input checks in section 12. If the new kernel fails, boot the known-working kernel via GRUB's advanced options (where available) and diagnose the build or binding problem. Do not regenerate the firmware solely because DKMS fails.

## 14. Future reinstall: restore the existing firmware instead of regenerating

This is a recommended future shortcut, not a second procedure tested in this session. The upstream guide documents restoring the personalised files from backup. Only use an archive generated for the **same physical T1 chip**, and only after identifying the correct Apple ESP.

After installing Linux, before enabling a Touch Bar driver:

1. Inspect model, USB state and EFI layout (section 3).
2. If the firmware is still intact and works after cold boot, leave it alone.
3. If missing, verify your personalised archive and back up the new ESP before extracting anything.
4. Restore the three files to the correct ESP and perform a full power-off/power-on.
5. If `8600` appears, install the patched driver and verify it. If not, follow the cold-boot failure branch rather than repeatedly overwriting files.

Example for the tested Linux-only ESP layout, with your archive and checksum in the current directory:

```bash
sha256sum -c t1-firmware-restored.tar.gz.sha256
tar -tzf t1-firmware-restored.tar.gz
findmnt /boot/efi
```

Check that the archive contains the expected `EFI/APPLE/EMBEDDEDOS` entries. Stop on any checksum error or unexpected path. After backing up the current ESP, restore only the needed directory from the trusted archive:

```bash
sudo tar -xzf t1-firmware-restored.tar.gz -C /boot/efi EFI/APPLE/EMBEDDEDOS
sync
sudo poweroff
```

Wait 30 seconds, power on and run `lsusb -d 05ac:`. This deliberately does not overwrite the new Ubuntu bootloader or restore an entire older ESP over a newer installation.

## 15. Rollback and alternative recovery routes

### Remove the patched Linux driver

If the driver itself is causing trouble, use the uninstaller from the pinned checkout after reviewing it. Save work and keep an external keyboard available.

```bash
cd ~/src/t1-touchbar
sudo ./uninstall.sh
sudo reboot
```

Inspect `dkms status`, module-loading files, the udev rules and the kernel log after reboot. Keep the recovered firmware intact; removing a Linux driver is not a reason to remove `EMBEDDEDOS`. If an automatic load causes a lockup, boot a usable recovery environment or known-good kernel and disable the specific driver/loading configuration before trying again.

If you need to reverse the USB service override, first understand that Ubuntu's original rule can again claim iBridge. Restore your previous local override if you saved one, or remove only the override created in section 5 to fall back to the packaged rule. Reload udev and restore the service's previous mask state. Avoid doing this while relying on the Touch Bar driver without testing the resulting behaviour.

### Firmware limitations

The initial EFI archive can recover bootloader files if needed, but the firmware utility also writes into the T1 itself. There is no complete rollback of those internal changes using a filesystem archive. Deleting the recovered files can return the T1 to recovery mode at the next boot and is not a useful routine rollback. Never erase the EFI partition to troubleshoot the Touch Bar.

### macOS-based recovery

If Linux regeneration cannot complete or its signing dependencies become unavailable, and no working same-device backup exists, macOS recovery or installation to an external drive may be worth investigating with model-specific instructions. macOS can restore T1 firmware in supported circumstances. This route was considered but not performed. Verify the destination carefully to avoid overwriting Ubuntu; there is no guarantee it works for every failure or firmware state.

### Alternative driver: t1bridge

The recovery utility suggests [standardagents/t1bridge](https://github.com/standardagents/t1bridge) for subsequent device support, including Touch ID. We did not install it or run the handover command. Its documented packaging targets Arch/Omarchy; Ubuntu use and fingerprint support were not tested. Do not combine it with the already-working patched `apple-ib-drv` stack without first reviewing its requirements and removing conflicts.

## 16. Actual recovery history versus the recommended clean path

The original investigation was iterative. This guide rearranges a few steps to make future installations less error-prone:

| Actual event | Recommended future action |
| --- | --- |
| Considered changing Linux distribution | Identify T1 and ESP state first; keep Ubuntu if otherwise suitable. |
| Found USB recovery mode and missing firmware | Diagnose before installing a driver. |
| Found an already-installed legacy driver stack | Skip installing it on a clean machine; isolate/remove it if already installed. |
| Preflight failed on legacy modules | Disable service, move rules and auto-load configuration, temporarily uninstall and blacklist modules, reboot. |
| Snap curl failed to write | Install native curl at the beginning. |
| Native automatic download hit a connection reset | Use the verified manual IPv4/HTTP 1.1 download and local package from the beginning. |
| Successful restore and ESP staging | Preserve the generated firmware before changing the driver. |
| Cold boot succeeded | Verify persistence before driver installation. |
| Reinstalled old DKMS module for inspection | Omit that detour on clean installations. |
| Found unsafe ACPI calls | Choose the pinned patched driver with protection active. |
| Rebooted and confirmed Esc and the illuminated bar | Finish the remaining acceptance tests and maintain backups. |

The clean path and each alternative are explicitly conditional: this document is a runbook, not a single script intended to be executed unattended. Exact hardware results are from the session; extra verification, future reinstall instructions, optional service restoration and rollback branches are recommendations or upstream-documented paths, not additional tests we performed.

## 17. References

- [t1-revive recovery utility](https://github.com/niconistal/t1-revive) — used v0.1.5 (`eb70a63`); see its caution, firmware and troubleshooting documentation.
- [Patched t1-touchbar driver](https://github.com/AJ-dev-i60/t1-touchbar) — used `20d65c7`.
- [Pinned driver installer source](https://raw.githubusercontent.com/AJ-dev-i60/t1-touchbar/20d65c7/install.sh) — verifies supported installer flags and installation logic.
- [MacBook Pro 2017 Ubuntu Touch Bar and Audio guide, Touch Bar chapter](https://github.com/m-mardani/macbook-pro-2017-ubuntu-touchbar-audio/blob/main/docs/04-touch-bar.md) — independent Ubuntu precedent and troubleshooting branches.
- [t1-revive issue #12: Ubuntu recovery and cold boot](https://github.com/niconistal/t1-revive/issues/12).
- [t1-revive issue #10: existing driver interferes with boot](https://github.com/niconistal/t1-revive/issues/10).
- [t1-revive issue #7: staged files not loaded after cold boot](https://github.com/niconistal/t1-revive/issues/7).
- [t1bridge alternative](https://github.com/standardagents/t1bridge).

Primary evidence: the actual terminal outputs and observed Touch Bar result from the 14–15 December 2026 troubleshooting session. The external references above supplement the conditional paths. The two short commit pins are retained from the successful procedure; future users should record their resolved full hashes. No credentials, device IDs or private firmware artefacts are included here.
