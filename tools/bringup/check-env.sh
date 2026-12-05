#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 The psi915 Authors. All rights reserved.
#
# check-env.sh: verify the prerequisites of one bring-up stage (docs/14)
# and refuse (exit 1) when a stage must not be attempted.
#
#   check-env.sh -s stage [-R root] [-o obj64|debug64] [-I] [-q]
#
#   -s stage   s0 .. s8 (docs/14 stage names); checks accumulate: s5 also
#              runs the s4 checks, and so on
#   -R root    root to inspect for installed files and /etc configuration:
#              / (default, the running system) or a mounted boot
#              environment (beadm mount psi915-s5 /mnt; -R /mnt). Kernel
#              state (mdb -k) is always that of the running system.
#   -o dir     object directory of the build to check (default obj64)
#   -I         accept that the GPU is translated by the IOMMU (immu) in
#              stage s5 and later; without -I that is a FAIL
#   -q         print FAIL and WARN lines only
#
# Always refused (FAIL), at every stage:
#   - another i915 driver: gfx-drm (driver/graphics/drm), recognised by
#     <root>/kernel/drv/amd64/i915, by the installed package, or by an i915
#     entry in <root>/etc/driver_aliases while psi915's module is absent;
#   - pci8086,5917 aliased to a driver other than i915.
# Refused from s5 on (unless -I): the GPU's DMA is translated by the immu
# (docs/11 section 10.1 recommends immu-gfxdvma-enable=false for the first
# modeset).
#
# Exit status: 0 = no FAIL (WARN lines may need attention), 1 = at least one
# FAIL: do not continue with this stage, 2 = usage error.
#
# Read-only. UNVERIFIED ON ILLUMOS (written without access to an illumos
# system); report false positives and false negatives.
#
set -u

. "$(dirname "$0")/lib.sh"

stage=
root=/
objdir=obj64
accept_immu=0
quiet=0

usage() { sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2; }

while getopts "s:R:o:Iqh" opt; do
	case $opt in
	s) stage=$OPTARG ;;
	R) root=$OPTARG ;;
	o) objdir=$OPTARG ;;
	I) accept_immu=1 ;;
	q) quiet=1 ;;
	*) usage ;;
	esac
done
case $stage in s[0-8]) ;; *) usage ;; esac
case $objdir in obj64|debug64) ;; *) usage ;; esac
n=${stage#s}
root=${root%/}
R=$root			# "" for /, else /mnt

nfail=0; nwarn=0; npass=0
pass() { npass=$((npass + 1)); [ "$quiet" = 1 ] || printf 'PASS  %s\n' "$*"; }
warn() { nwarn=$((nwarn + 1)); printf 'WARN  %s\n' "$*"; }
fail() { nfail=$((nfail + 1)); printf 'FAIL  %s\n' "$*"; }
info() { [ "$quiet" = 1 ] || printf 'INFO  %s\n' "$*"; }

# sysset file module:var: print the value of an uncommented "set module:var"
# line of an /etc/system file, or nothing.
sysset() {
	[ -r "$1" ] || return 0
	awk -v v="$2" '
		{ sub(/\*.*/, "") }			# comment
		$1 == "set" {
			l = $0; sub(/^[ \t]*set[ \t]+/, "", l)
			split(l, a, "="); k = a[1]; gsub(/[ \t]/, "", k)
			if (k == v) { val = a[2]; gsub(/[ \t]/, "", val) }
		}
		END { if (val != "") print val }' "$1"
}

running_root=0
[ -z "$R" ] && running_root=1

echo "psi915 check-env: stage $stage, root ${root:-/}, objdir $objdir"

# --- every stage ------------------------------------------------------------
if bu_is_illumos; then
	pass "uname -s is SunOS ($(uname -v 2>/dev/null))"
else
	fail "not an illumos system (uname -s = $(uname -s)); the stages run on illumos"
fi
k=$(isainfo -k 2>/dev/null)
if [ "$k" = amd64 ]; then pass "64-bit kernel (isainfo -k = amd64)"
elif bu_is_illumos; then fail "kernel ISA is '$k', psi915 builds amd64 modules only"
fi
if bu_is_root; then pass "running as root"
else warn "not root: kernel state (mdb -k) cannot be checked; rerun as root"
fi

# gfx-drm / foreign i915 conflict (always refused).
conflict=0
if [ -e "$R/kernel/drv/amd64/i915" ]; then
	fail "$R/kernel/drv/amd64/i915 exists: gfx-drm's i915 (driver/graphics/drm) is installed. It owns the driver name i915 and shadows /usr/kernel. Remove it first: pkg uninstall driver/graphics/drm (or rem_drv i915 and remove the file)"
	conflict=1
fi
if [ "$running_root" = 1 ] && bu_have pkg; then
	if pkg list -H driver/graphics/drm >/dev/null 2>&1; then
		fail "package driver/graphics/drm (gfx-drm) is installed: pkg uninstall driver/graphics/drm"
		conflict=1
	fi
fi
da=$R/etc/driver_aliases
if [ -r "$da" ]; then
	i915al=$(awk '$1 == "i915" { print $2 }' "$da" | tr '\n' ' ')
	if [ -n "$i915al" ] && [ ! -e "$R/usr/kernel/drv/amd64/i915" ]; then
		fail "$da has i915 aliases ($i915al) but psi915's $R/usr/kernel/drv/amd64/i915 is not installed: a foreign i915 (gfx-drm) registration. rem_drv${R:+ -b $R} i915 after removing gfx-drm"
		conflict=1
	fi
	other=$(awk '$2 == "\"pci8086,5917\"" && $1 != "i915" { print $1 }' "$da" | tr '\n' ' ')
	if [ -n "$other" ]; then
		fail "pci8086,5917 is aliased to '$other' in $da: only one driver may own the GPU"
		conflict=1
	fi
	[ "$conflict" = 0 ] && pass "no gfx-drm / foreign i915 registration in ${root:-/}"
else
	warn "cannot read $da"
fi
if [ -r "$R/etc/name_to_major" ] && grep -q '^i915[[:space:]]' "$R/etc/name_to_major" && \
    [ ! -e "$R/usr/kernel/drv/amd64/i915" ] && [ ! -e "$R/kernel/drv/amd64/i915" ]; then
	warn "i915 is in $R/etc/name_to_major but no i915 module exists: stale registration (rem_drv${R:+ -b $R} i915)"
fi

# --- s1, s3: build prerequisites -----------------------------------------------
if [ "$n" -ge 1 ]; then
	for t in gmake gcc; do
		if bu_have $t; then pass "$t: $(command -v $t)"
		else fail "$t not found (OpenIndiana: pkg install developer/build/gnu-make developer/gcc-13; Tribblix: zap install-overlay develop)"
		fi
	done
	if bu_have gcc; then
		gv=$(gcc -dumpversion 2>/dev/null)
		info "gcc version $gv"
		# The illumos-patched gcc knows -msave-args.
		if echo 'int x;' | gcc -msave-args -x c -c -o /dev/null - >/dev/null 2>&1; then
			pass "gcc accepts -msave-args (illumos-patched gcc)"
		else
			warn "gcc rejects -msave-args: not the illumos gcc; build with ILLUMOS_GCC_FLAGS= (mdb ::stack loses arguments)"
		fi
	fi
	if [ -x /usr/bin/ld ]; then
		tmp=${TMPDIR:-/tmp}/psi915-ldtest.$$
		mkdir -p "$tmp"
		if echo 'int psi915_ld_probe;' | gcc -x c -c -o "$tmp/a.o" - >/dev/null 2>&1 && \
		    /usr/bin/ld -r -ztype=kmod -o "$tmp/b" "$tmp/a.o" >/dev/null 2>&1; then
			pass "/usr/bin/ld accepts -ztype=kmod"
		else
			warn "/usr/bin/ld -ztype=kmod failed: build with LD_KMOD_TYPE=-r (older ld)"
		fi
		rm -rf "$tmp"
	else
		fail "/usr/bin/ld missing"
	fi
	for h in sys/ddi.h sys/sunddi.h sys/modctl.h sys/ddi_intr.h sys/gfx_private.h; do
		if [ -r "/usr/include/$h" ]; then pass "header /usr/include/$h"
		else
			case $h in
			sys/gfx_private.h) warn "no /usr/include/$h (shipped by system/header on recent illumos; otherwise pass KERNEL_INC=<proto>/usr/include)" ;;
			*) fail "no /usr/include/$h: install system/header (OpenIndiana) or the develop overlay (Tribblix)" ;;
			esac
		fi
	done
	if [ -x /opt/onbld/bin/i386/ctfconvert ] || bu_have ctfconvert; then
		pass "ctfconvert present (modules get CTF for mdb/DTrace)"
	else
		warn "no ctfconvert: modules build without CTF; mdb ::print and DTrace args[] lose types (OpenIndiana: pkg install developer/build/onbld)"
	fi
fi

# --- s2: kernel tests in the VM ----------------------------------------------------
if [ "$n" -ge 2 ]; then
	kf=$(bu_mdb_val kmem_flags/X)
	if [ -z "$kf" ]; then warn "cannot read kmem_flags (needs root and mdb -k on illumos)"
	elif [ "$kf" = f ] || [ "$kf" = 0xf ] || [ "$kf" = F ]; then pass "kmem_flags = 0x$kf"
	else
		if [ "$n" -le 3 ]; then
			warn "kmem_flags = 0x$kf; stage s2 expects 0xf (set kmem_flags = 0xf in /etc/system, reboot) for ::findleaks"
		else
			info "kmem_flags = 0x$kf"
		fi
	fi
	if bu_have dumpadm; then
		if dumpadm 2>/dev/null | grep -q 'Dump device: *none'; then
			fail "no dump device configured (dumpadm): a panic would leave nothing to analyse"
		else
			pass "dump device configured ($(dumpadm 2>/dev/null | awk -F': *' '/Dump device/ { print $2 }'))"
		fi
		if dumpadm 2>/dev/null | grep -q 'Savecore enabled: *no'; then
			warn "savecore disabled: dumpadm -y"
		fi
	fi
fi
if [ "$n" -eq 2 ]; then
	if [ -e "$R/usr/kernel/misc/amd64/linuxkpi" ]; then pass "linuxkpi installed in $R/usr/kernel/misc/amd64"
	else warn "linuxkpi not installed under ${root:-/} (gmake install DESTDIR=... or copy; see docs/14 S2)"
	fi
	for m in lkpi_ktest lkpi_toy; do
		if [ -e "$bu_top/build/$m/$objdir/$m" ] || [ -e "$bu_top/build/$m/debug64/$m" ]; then pass "$m built"
		else warn "$m not built (gmake kmod DEBUG=1)"
		fi
	done
	if prtconf -pv 2>/dev/null | grep -q 'device-id: *000011e8'; then
		pass "QEMU edu device (1234:11e8) present"
	else
		warn "no QEMU edu device (1234:11e8): the lkpi_toy part of S2 needs QEMU with -device edu"
	fi
fi

# --- s3: built graphics modules ------------------------------------------------------
if [ "$n" -ge 3 ]; then
	dbg=
	[ "$objdir" = debug64 ] && dbg=" DEBUG=1"
	for m in linuxkpi linuxkpi_gpl_g1 drm:linuxkpi_drm linuxkpi_gpl_g2 i915; do
		d=${m%%:*}; f=${m#*:}
		if [ -s "$bu_top/build/$d/$objdir/$f" ]; then pass "built: build/$d/$objdir/$f"
		else fail "missing build/$d/$objdir/$f (scripts/build-gfx.sh all$dbg)"
		fi
	done
fi

# --- s4 and later: the laptop ------------------------------------------------------
if [ "$n" -ge 4 ]; then
	if prtconf -pv 2>/dev/null | grep -q 'device-id: *00005917'; then
		pass "GPU 8086:5917 present (Kaby Lake-R GT2)"
	else
		warn "no PCI device-id 5917 in prtconf -pv: not the Latitude 5420 Rugged (or prtconf failed)"
	fi
	if bu_have beadm; then
		nbe=$(beadm list -H 2>/dev/null | wc -l | tr -d ' ')
		if [ "${nbe:-0}" -ge 2 ]; then pass "$nbe boot environments (a fallback exists)"
		else fail "only ${nbe:-0} boot environment: create the test BE first (beadm create psi915-s$n), never install into the running one"
		fi
		act=$(beadm list -H 2>/dev/null | awk -F';' '$3 ~ /N/ { print $1 }')
		info "booted BE: ${act:-unknown}"
	else
		fail "beadm not found"
	fi
	if [ "$running_root" = 1 ]; then
		info "checking the running root; before rebooting into a test BE check it with -R /mnt"
	fi
	for f in usr/kernel/misc/amd64/linuxkpi usr/kernel/misc/amd64/linuxkpi_gpl_g1 \
	    usr/kernel/misc/amd64/linuxkpi_drm usr/kernel/misc/amd64/linuxkpi_gpl_g2 \
	    usr/kernel/drv/amd64/i915 usr/kernel/drv/i915.conf; do
		if [ -e "$R/$f" ]; then pass "installed: ${root:-}/$f"
		else fail "not installed: ${root:-}/$f (scripts/install-all.sh -R ${root:-/} -o $objdir)"
		fi
	done
	if [ -e "$R/usr/lib/firmware/i915/kbl_dmc_ver1_04.bin" ]; then pass "DMC firmware present"
	else warn "no $R/usr/lib/firmware/i915/kbl_dmc_ver1_04.bin: DC states stay off (not fatal; scripts/fetch-i915-firmware.sh)"
	fi
	if [ -r "$da" ] && awk '$1 == "i915" && $2 == "\"pci8086,5917\"" { f = 1 } END { exit !f }' "$da"; then
		info "i915 is registered for pci8086,5917 in $da: i915 attaches at boot"
	else
		info "i915 not registered in $da (S4a: modules load without a device; S4b on: add_drv${R:+ -b $R}, see scripts/install-all.sh -d)"
	fi
	# /usr must be on the root dataset for boot-time attach from /usr/kernel.
	if [ "$running_root" = 1 ]; then
		r1=$(df -k / 2>/dev/null | awk 'NR == 2 { print $1 }')
		r2=$(df -k /usr 2>/dev/null | awk 'NR == 2 { print $1 }')
		if [ -n "$r1" ] && [ "$r1" = "$r2" ]; then pass "/usr is on the root file system ($r1)"
		elif [ -n "$r1" ]; then warn "/usr ($r2) is not on the root file system ($r1): boot-time attach from /usr/kernel can fail"
		fi
	fi
	sp=$(bu_mdb_val snooping/D)
	[ "$sp" = 1 ] && pass "snooping = 1 (deadman timer panics a hard hang into a dump)"
	[ "$sp" = 0 ] && warn "snooping = 0: set snooping = 1 in the test BE's /etc/system so a hard hang produces a dump"
	con=$(eeprom console 2>/dev/null | sed -n 's/^console=//p')
	lc=$(cat "$R/boot/loader.conf" "$R/boot/loader.conf.local" 2>/dev/null | sed -n 's/^[[:space:]]*console="\{0,1\}\([^"]*\)"\{0,1\}.*/\1/p' | tail -1)
	case "$con $lc" in
	*tty*) pass "serial console configured (eeprom: ${con:-unset}, loader.conf: ${lc:-unset})" ;;
	*) warn "no serial console configured (eeprom console=${con:-unset}, loader.conf console=${lc:-unset}): set it at the loader for test boots (docs/14 serial setup)" ;;
	esac
	ses=$R/etc/system
	nm=$(sysset "$ses" i915:psi915_nomodeset)
	if [ "$n" -eq 4 ]; then
		case $nm in
		1|0x1) pass "$ses sets i915:psi915_nomodeset = 1 (console-only attach)" ;;
		*) fail "$ses does not set i915:psi915_nomodeset = 1: stage s4 must boot console-only. Add 'set i915:psi915_nomodeset = 1' to the test BE's /etc/system" ;;
		esac
	elif [ -n "$nm" ] && [ "$nm" != 0 ]; then
		warn "$ses still sets i915:psi915_nomodeset = $nm: no modeset will happen"
	fi
fi

# --- s5 and later: IOMMU -------------------------------------------------------------
if [ "$n" -ge 5 ]; then
	ses=$R/etc/system
	cfg_gfx=$(sysset "$ses" rootnex:immu_gfxdvma_enable)
	cfg_dvma=$(sysset "$ses" rootnex:immu_dvma_enable)
	cfg_en=$(sysset "$ses" rootnex:immu_enable)
	cfg_ovr=$(sysset "$ses" linuxkpi:linuxkpi_iommu_mapped)
	lprop=$(cat "$R/boot/loader.conf" "$R/boot/loader.conf.local" 2>/dev/null | grep -E '^[[:space:]]*immu-(gfxdvma-|dvma-)?enable[[:space:]]*=[[:space:]]*"?false' | head -1)
	cfg_off=0
	[ "$cfg_gfx" = 0 ] || [ "$cfg_dvma" = 0 ] || [ "$cfg_en" = 0 ] || [ -n "$lprop" ] && cfg_off=1
	if [ "$cfg_off" = 1 ]; then
		pass "${root:-/} keeps the GPU out of the IOMMU at next boot (${cfg_gfx:+rootnex:immu_gfxdvma_enable=$cfg_gfx }${cfg_dvma:+immu_dvma_enable=$cfg_dvma }${cfg_en:+immu_enable=$cfg_en }${lprop})"
	elif [ "$running_root" = 0 ]; then
		if [ "$accept_immu" = 1 ]; then
			warn "${root} does not disable graphics DVMA; accepted with -I (or you will type -B immu-gfxdvma-enable=false at the loader)"
		else
			fail "${root} does not keep the GPU out of the IOMMU: add 'set rootnex:immu_gfxdvma_enable = 0' to ${root}/etc/system (docs/11 10.1), or plan to boot with -B immu-gfxdvma-enable=false and rerun with -I"
		fi
	fi
	[ -n "$cfg_ovr" ] && info "linuxkpi:linuxkpi_iommu_mapped = $cfg_ovr in $ses (-1 automatic, 0 never, 1 always)"
	if [ "$running_root" = 1 ]; then
		ir=$(bu_mdb_val immu_running/D); ie=$(bu_mdb_val immu_dvma_enable/D); ig=$(bu_mdb_val immu_gfxdvma_enable/D)
		if [ -z "$ir$ie$ig" ]; then
			warn "cannot read immu_running/immu_dvma_enable/immu_gfxdvma_enable (needs root and drv/rootnex symbols)"
		elif [ "$ir" = 1 ] && [ "$ie" = 1 ] && [ "$ig" = 1 ]; then
			if [ "$accept_immu" = 1 ]; then
				warn "running kernel translates GPU DMA (immu_running=1 dvma=1 gfxdvma=1); accepted with -I"
			else
				fail "running kernel translates GPU DMA (immu_running=$ir immu_dvma_enable=$ie immu_gfxdvma_enable=$ig): the first modeset (s5) runs with the GPU outside the IOMMU; boot with -B immu-gfxdvma-enable=false or set rootnex:immu_gfxdvma_enable = 0 (docs/11 10.1). Override with -I once S6 passed"
			fi
		else
			pass "running kernel does not translate GPU DMA (immu_running=$ir immu_dvma_enable=$ie immu_gfxdvma_enable=$ig)"
		fi
	fi
fi

# --- s8: userland --------------------------------------------------------------------
if [ "$n" -ge 8 ]; then
	for b in modetest kmscube; do
		if [ -x "$R/opt/psi915/bin/$b" ]; then pass "/opt/psi915/bin/$b"
		else fail "/opt/psi915/bin/$b missing (userland/build.sh libdrm kmscube)"
		fi
	done
	if [ -x "$R/opt/psi915/bin/Xorg" ]; then pass "/opt/psi915/bin/Xorg"
	else warn "/opt/psi915/bin/Xorg missing (userland/build.sh xorg-server); only kmscube can run"
	fi
	if [ "$running_root" = 1 ]; then
		if [ -e /dev/dri/card0 ]; then pass "/dev/dri/card0 exists"
		else fail "/dev/dri/card0 missing: i915 not attached with DRM (S5/S6 not passed) or devlink.tab line missing"
		fi
		if [ -e /dev/dri/renderD128 ]; then pass "/dev/dri/renderD128 exists"
		else warn "/dev/dri/renderD128 missing"
		fi
	fi
fi

echo "summary: $npass pass, $nwarn warn, $nfail fail"
if [ "$nfail" -gt 0 ]; then
	echo "REFUSED: fix the FAIL items before stage $stage (docs/14)."
	exit 1
fi
exit 0
