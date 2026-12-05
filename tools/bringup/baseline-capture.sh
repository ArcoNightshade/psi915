#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 The psi915 Authors. All rights reserved.
#
# baseline-capture.sh: record the state of an illumos system before any
# psi915 module is installed or loaded (stage S0 of docs/14), or again
# after a stage, for comparison (S6).
#
#   baseline-capture.sh [-o outdir] [-t tag] [-R root]
#
#   -o outdir  parent directory (default /var/tmp)
#   -t tag     label in the directory name (default "s0")
#   -R root    also read /etc files of a mounted boot environment
#              (beadm mount <be> /mnt; -R /mnt)
#
# Writes <outdir>/psi915-baseline-<host>-<tag>-<date>/ and a .tar.gz of it.
# Read-only: runs only query commands (uname, prtconf, modinfo, pkg list,
# beadm list, dumpadm with no options, mdb -k reads of variables, ...).
# Root is needed for the mdb -k part and some prtconf output; without root
# those files say "skipped".
#
# UNVERIFIED ON ILLUMOS (written without access to an illumos system).
#
set -u

. "$(dirname "$0")/lib.sh"

outparent=/var/tmp
tag=s0
broot=

while getopts "o:t:R:h" opt; do
	case $opt in
	o) outparent=$OPTARG ;;
	t) tag=$OPTARG ;;
	R) broot=$OPTARG ;;
	*) sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2 ;;
	esac
done

bu_is_illumos || bu_log "warning: not illumos (uname -s = $(uname -s)); most captures will be empty"
bu_is_root || bu_log "warning: not root; mdb -k and some prtconf data are skipped"

out=$outparent/psi915-baseline-$(bu_host)-$tag-$(bu_stamp)
mkdir -p "$out" || bu_die "cannot create $out"
bu_log "writing $out"

# --- system identity -------------------------------------------------------
bu_capture "$out" uname uname -a
bu_capture "$out" uname-v uname -v
bu_capture "$out" release cat /etc/release
bu_capture "$out" isainfo isainfo -kv
bu_capture "$out" psrinfo psrinfo -pv
bu_capture "$out" prtdiag prtdiag -v
bu_capture "$out" smbios smbios
bu_capture "$out" uptime uptime
bu_capture "$out" date date -u

# --- packages and toolchain --------------------------------------------------
if bu_have pkg; then
	bu_capture "$out" pkg-entire pkg info entire
	bu_capture "$out" pkg-list pkg list
	bu_capture "$out" pkg-drm pkg list -a driver/graphics/drm
	bu_capture "$out" pkg-publisher pkg publisher
fi
if bu_have zap; then
	bu_capture "$out" zap-overlays zap list-overlays
	bu_capture "$out" zap-installed zap list
fi
bu_capture "$out" gcc-v gcc -v
for g in /usr/gcc/*/bin/gcc /opt/gcc*/bin/gcc; do
	[ -x "$g" ] || continue
	bu_capture "$out" "gcc-$(echo "$g" | tr '/' '_')" "$g" --version
done
bu_capture "$out" gmake gmake --version
bu_capture "$out" ld-V /usr/bin/ld -V
bu_capture "$out" ctfconvert sh -c 'ls -l /opt/onbld/bin/i386/ctfconvert /opt/onbld/bin/i386/ctfmerge /usr/bin/ctfconvert /usr/bin/ctfmerge 2>&1'
bu_capture "$out" headers sh -c 'ls -l /usr/include/sys/ddi.h /usr/include/sys/sunddi.h /usr/include/sys/modctl.h /usr/include/sys/gfx_private.h /usr/include/sys/visual_io.h 2>&1'
bu_capture "$out" mdb-modules sh -c 'ls /usr/lib/mdb/kvm/amd64 2>&1'

# --- GPU and PCI -------------------------------------------------------------
bu_capture "$out" prtconf-pv prtconf -pv
bu_capture "$out" prtconf-D prtconf -D
bu_capture "$out" prtconf-d prtconf -d
bu_capture "$out" prtconf-v prtconf -v
if bu_have pcieadm; then
	bu_capture "$out" pcieadm pcieadm show-devs
fi
if bu_have scanpci; then
	bu_capture "$out" scanpci scanpci -v
fi
# Extract the Intel display function (vendor 8086, class 0300xx) from prtconf -pv.
prtconf -pv 2>/dev/null | awk '
	/^ *Node 0x/ { if (blk != "" && v && d) print blk "\n"; blk = $0; v = 0; d = 0; next }
	{ blk = blk "\n" $0 }
	/vendor-id: *00008086/ { v = 1 }
	/class-code: *0003/ { d = 1 }
	END { if (blk != "" && v && d) print blk }' >"$out/gpu-node.txt" 2>&1
gpuid=$(awk '/device-id:/ { sub(/.*device-id: */, ""); print; exit }' "$out/gpu-node.txt")
bu_log "GPU device-id from prtconf -pv: ${gpuid:-not found} (expected 00005917 on the Latitude 5420 Rugged; 0000xxxx in a VM)"

# --- current driver bindings -------------------------------------------------
bu_capture "$out" modinfo modinfo
bu_capture "$out" driver-aliases-gfx sh -c "grep -n -i -e i915 -e vgatext -e 'pci8086,59' -e 'pciclass,0300' -e lkpi -e 'pci1234,11e8' /etc/driver_aliases"
bu_capture "$out" name-to-major-gfx sh -c "grep -n -i -e i915 -e vgatext -e lkpi -e drm /etc/name_to_major"
bu_capture "$out" minor-perm-gfx sh -c "grep -n -i -e i915 -e vgatext -e lkpi /etc/minor_perm"
bu_capture "$out" devlink-tab sh -c "grep -n -i -e drm -e dri /etc/devlink.tab"
bu_capture "$out" i915-files sh -c 'ls -l /kernel/drv/amd64/i915 /kernel/drv/i915.conf /usr/kernel/drv/amd64/i915 /usr/kernel/drv/i915.conf /usr/kernel/misc/amd64/linuxkpi* /kernel/misc/amd64/drm /usr/lib/firmware/i915 2>&1'
bu_capture "$out" dev-nodes sh -c 'ls -lL /dev/fb /dev/fbs /dev/dri /dev/console 2>&1; ls -l /dev/fb /dev/dri 2>&1'
bu_capture "$out" xorg sh -c 'Xorg -version 2>&1; ls -l /usr/bin/Xorg /opt/psi915/bin 2>&1'

# --- boot environment, boot config, dump config --------------------------------
bu_capture "$out" beadm beadm list
bu_capture "$out" beadm-a beadm list -a
bu_capture "$out" bootadm-menu bootadm list-menu
bu_capture "$out" loader-conf sh -c 'for f in /boot/loader.conf /boot/loader.conf.local /boot/conf.d/*; do [ -f "$f" ] && { echo "== $f"; cat "$f"; }; done'
bu_capture "$out" bootenv-rc sh -c 'cat /boot/solaris/bootenv.rc 2>&1'
bu_capture "$out" eeprom eeprom
bu_capture "$out" etc-system sh -c 'cat /etc/system 2>&1; ls -l /etc/system.d 2>&1 && cat /etc/system.d/* 2>&1'
bu_capture "$out" dumpadm dumpadm
bu_capture "$out" swap swap -lh
bu_capture "$out" zpool zpool status
bu_capture "$out" zfs zfs list -o name,used,avail,mountpoint,canmount
bu_capture "$out" df df -h / /usr /var /var/crash /var/tmp
bu_capture "$out" svcs-x svcs -xv
bu_capture "$out" console-login svcs -a console-login
bu_capture "$out" syslog-conf cat /etc/syslog.conf
bu_capture "$out" kbd-default cat /etc/default/kbd
bu_capture "$out" coreadm coreadm

# --- kernel state (mdb -k, read-only) -------------------------------------------
bu_mdbk "$out" mdb-status '::status'
bu_mdbk "$out" mdb-tunables 'kmem_flags/X
moddebug/X
snooping/D
immu_enable/D
immu_dvma_enable/D
immu_gfxdvma_enable/D
immu_running/D'
bu_mdbk "$out" mdb-interrupts '::interrupts -d'
bu_mdbk "$out" mdb-modinfo '::modinfo'
bu_capture "$out" immu-messages sh -c "grep -i -e immu -e dmar /var/adm/messages* 2>&1 | tail -200"
bu_capture "$out" gfx-messages sh -c "grep -i -e i915 -e vgatext -e gfx -e linuxkpi -e drm /var/adm/messages* 2>&1 | tail -400"
bu_capture "$out" fmadm fmadm faulty
bu_capture "$out" fmdump-e sh -c 'fmdump -e 2>&1 | tail -100'

# --- the source tree this capture belongs to --------------------------------------
if [ -n "$bu_top" ] && { [ -d "$bu_top/.git" ] || [ -f "$bu_top/.git" ]; }; then
	bu_capture "$out" git sh -c "cd '$bu_top' && git log -1 --format='%H %cd %s' && git status --short | head -50"
fi

# --- a mounted boot environment (-R) ------------------------------------------------
if [ -n "$broot" ]; then
	for f in etc/driver_aliases etc/name_to_major etc/minor_perm etc/devlink.tab etc/system; do
		n=be-$(echo "$f" | tr '/' '_')
		bu_capture "$out" "$n" sh -c "grep -n -i -e i915 -e psi915 -e linuxkpi -e lkpi -e immu -e drm -e kmem_flags '$broot/$f'"
	done
	bu_capture "$out" be-files sh -c "ls -l '$broot/usr/kernel/drv/amd64' '$broot/usr/kernel/misc/amd64' '$broot/usr/lib/firmware/i915' '$broot/kernel/drv/amd64/i915' 2>&1"
fi

{
	echo "psi915 baseline capture, tag $tag"
	echo "host $(bu_host), $(date)"
	echo "GPU device-id: ${gpuid:-not found}"
	echo "files:"
	ls "$out"
} >"$out/SUMMARY.txt"

tgz=$(bu_tar "$out")
bu_log "done: $out"
[ -n "${tgz:-}" ] && bu_log "send back: $tgz"
exit 0
