#!/usr/bin/env bash
# MacBookPro14,3 / Mint 22.3 / Ubuntu noble HWE 7.0 / DKMS 3.0.11
# Explicit build only. Does not install a module or reboot.
set -euo pipefail
umask 022
export PATH=/usr/sbin:/usr/bin:/sbin:/bin
module=snd_hda_macbookpro
version=0.1
conf=/etc/dkms/${module}-${version}.conf
archive=/usr/src/linux-source-7.0.0.tar.bz2
repo=https://git.launchpad.net/~ubuntu-kernel/ubuntu/+source/linux/+git/noble
cache=/var/cache/mbp-audio-hwe
fail() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
usage() { printf 'Usage: %s guard | status | build KERNEL\n' "$0"; }
guard_text() { printf '%s\n' '# Managed by mbp-audio-kernel-guard.sh' 'AUTOINSTALL=""' 'BUILD_EXCLUSIVE_KERNEL="^$"'; }
check_overrides() {
  local f
  shopt -s nullglob
  for f in /etc/dkms/${module}-${version}-*.conf; do
    fail "More-specific DKMS override exists: $f (review manually)"
  done
}
check_guard() {
  check_overrides
  [[ -f $conf && ! -L $conf ]] && cmp -s "$conf" <(guard_text) || fail "Guard missing or changed; run guard and review existing overrides."
}
[[ $# -ge 1 ]] || { usage; exit 2; }
case "$1" in
status)
  [[ $# == 1 ]] || fail 'status takes no arguments'
  check_guard
  cat "$conf"
  dkms status
  printf '\nSelected codec on running kernel:\n'
  modinfo -n snd_hda_codec_cs8409
  exit 0 ;;
guard|build) [[ $EUID == 0 ]] || fail 'Run this action using sudo' ;;
*) usage; exit 2 ;;
esac
# One controlled invocation at a time; do not run apt/DKMS concurrently.
exec 9>/run/lock/mbp-audio-kernel-guard.lock
flock -n 9 || fail 'Another guard operation is active'
[[ $(uname -m) == x86_64 ]] || fail 'Only x86_64 supported'
[[ $(cat /sys/class/dmi/id/product_name) == MacBookPro14,3 ]] || fail 'Only MacBookPro14,3 supported'
[[ -f /etc/os-release ]] || fail 'Missing os-release'
# shellcheck disable=SC1091
. /etc/os-release
[[ ${ID:-} == linuxmint && ${UBUNTU_CODENAME:-} == noble ]] || fail 'Only Mint on Ubuntu noble supported'
[[ $(dkms --version) == 'dkms-3.0.11' ]] || fail 'Review guard semantics for this DKMS version first'
[[ -r /var/lib/dkms/$module/$version/source/dkms.conf ]] || fail 'Audio DKMS source not registered or missing'
if [[ $1 == guard ]]; then
  [[ $# == 1 ]] || fail 'guard takes no arguments'
  check_overrides
  if [[ -e $conf || -L $conf ]]; then
    check_guard
    printf 'Guard already installed.\n'
  else
    install -d -m 755 /etc/dkms
    tmp=$(mktemp /etc/dkms/.mbp-audio.XXXXXX)
    guard_text > "$tmp"
    chmod 644 "$tmp"
    mv -T -- "$tmp" "$conf"
    printf 'Guard installed: %s\n' "$conf"
  fi
  cat "$conf"
  exit 0
fi
[[ $# == 2 ]] || fail 'Provide one explicit target kernel'
check_guard
k=$2
[[ $k =~ ^7\.0\.0-([0-9]+)-generic$ ]] || fail 'Only 7.0.0 HWE generic kernels supported; review new series manually'
abi=${BASH_REMATCH[1]}
[[ -e /lib/modules/$k/build/Makefile && -f /boot/vmlinuz-$k ]] || fail 'Install target kernel and headers first'
[[ $(dpkg-query -W -f='${db:Status-Status}' "linux-modules-$k") == installed ]] || fail 'Target modules package not installed'
[[ $(dpkg-query -W -f='${db:Status-Status}' "linux-headers-$k") == installed ]] || fail 'Target headers not installed'
pkg=$(dpkg-query -W -f='${source:Package}' "linux-modules-$k")
ver=$(dpkg-query -W -f='${source:Version}' "linux-modules-$k")
hver=$(dpkg-query -W -f='${source:Version}' "linux-headers-$k")
hpkg=$(dpkg-query -W -f='${source:Package}' "linux-headers-$k")
[[ $pkg == linux-hwe-7.0 && $hpkg == "$pkg" && $hver == "$ver" ]] || fail 'Kernel source and headers do not match'
[[ $ver =~ ^7\.0\.0-${abi}\.[0-9]+~24\.04\.[0-9]+$ ]] || fail "Unexpected Ubuntu source version: $ver"
tag=Ubuntu-hwe-7.0-${ver/\~/_}
ref=refs/tags/$tag
status=$(dkms status -m "$module" -v "$version" -k "$k")
[[ $status != *': built'* && $status != *': installed'* ]] || fail 'Target already built/installed; no forced rebuild performed'
printf 'Target: %s\nSource: %s %s\nTag: %s\n' "$k" "$pkg" "$ver" "$tag"
printf 'This fetches Ubuntu source and builds only. Do not run package upgrades concurrently.\n'
read -r -p 'Type BUILD to proceed: ' answer
[[ $answer == BUILD ]] || fail 'Cancelled'
install -d -m 755 "$cache"
work=$(mktemp -d "$cache/.work.XXXXXX")
cleanup() { rm -rf -- "$work"; }
trap cleanup EXIT
# Fetch a fresh exact tag rather than trusting a same-version cached tarball.
remote=$(git ls-remote --exit-code --tags "$repo" "$ref") || fail 'Exact source tag unavailable'
[[ $remote =~ ^([0-9a-f]{40})[[:space:]]+$ref$ ]] || fail 'Unexpected tag lookup result'
remote_oid=${BASH_REMATCH[1]}
git init -q "$work/git"
git -C "$work/git" fetch --depth=1 "$repo" "$ref:$ref"
[[ $(git -C "$work/git" rev-parse "$ref") == "$remote_oid" ]] || fail 'Tag changed during download'
commit=$(git -C "$work/git" rev-parse "$ref^{commit}")
git -C "$work/git" archive --format=tar --prefix=linux-source-7.0.0/ "$commit" sound/hda | bzip2 > "$work/hda.tar.bz2"
tar -tjf "$work/hda.tar.bz2" > "$work/files"
for path in codecs/cirrus/cs8409.c codecs/cirrus/cs8409.h codecs/generic.h; do
  grep -Fxq "linux-source-7.0.0/sound/hda/$path" "$work/files" || fail "Missing $path"
done
out=$cache/$ver
install -d -m 755 "$out"
install -m 644 "$work/hda.tar.bz2" "$out/hda.tar.bz2"
sha256sum "$out/hda.tar.bz2" > "$out/SHA256SUMS"
printf 'kernel=%s\nsource_package=%s\nsource_version=%s\ntag=%s\ntag_oid=%s\ncommit=%s\n' "$k" "$pkg" "$ver" "$tag" "$remote_oid" "$commit" > "$out/provenance.txt"
# Preserve the old global archive; only our explicit build may bypass the guard.
# Atomic replacement avoids partially written archives.
if [[ -e $archive || -L $archive ]]; then
  [[ -f $archive && ! -L $archive ]] || fail 'Unexpected archive path type'
  cp -p -- "$archive" "$out/previous-global.tar.bz2"
fi
tmp=$(mktemp /usr/src/.mbp-audio.XXXXXX)
install -m 644 "$out/hda.tar.bz2" "$tmp"
mv -T -- "$tmp" "$archive"
cmp -s "$archive" "$out/hda.tar.bz2" || fail 'Archive verification failed'
check_guard
# Override only for this command; never change the persistent closed guard.
regex="^${k//./[.]}$"
dkms build -m "$module" -v "$version" -k "$k" --directive="BUILD_EXCLUSIVE_KERNEL=$regex"
status=$(dkms status -m "$module" -v "$version" -k "$k")
printf '%s\n' "$status"
[[ $status == *': built'* ]] || fail 'DKMS did not report built'
check_guard
printf '\nBuilt only, NOT installed. Review build warnings and provenance at %s.\n' "$out"
printf 'After review, install explicitly: sudo dkms install -m %s -v %s -k %s\n' "$module" "$version" "$k"
printf 'Keep the old kernel; then verify module path and runtime tests.\n'
