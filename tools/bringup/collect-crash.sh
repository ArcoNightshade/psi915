#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 The psi915 Authors. All rights reserved.
#
# collect-crash.sh: turn a crash dump (or the live kernel) into a small
# tarball of mdb output for the psi915 developers (docs/14 "What to send").
#
#   collect-crash.sh [-d crashdir] [-n N] [-o outdir] [-K] [-T secs]
#   collect-crash.sh -L [-o outdir] [-T secs]
#
#   -d crashdir  savecore directory (default: "Savecore directory" of dumpadm)
#   -n N         dump number (default: the highest vmdump.N / vmcore.N)
#   -L           live kernel instead of a dump (mdb -k; read-only dcmds;
#                use after a hang you could still log in to, or after a
#                failed modload)
#   -o outdir    parent directory for the result (default /var/tmp)
#   -K           also put unix.N and vmcore.N in the tarball (large: the
#                vmcore is the size of the kernel memory in use)
#   -T secs      time limit per mdb run where timeout(1) exists (default
#                600; ::findleaks and ::kmem_verify can take minutes)
#
# For a compressed dump (vmdump.N, the default since illumos made savecore
# compress), it runs "savecore -f <crashdir>/vmdump.N <workdir>" to expand
# it into a NEW directory under outdir; it never writes into crashdir and
# never touches the dump device. Check free space first: the expanded
# vmcore can be several GiB.
#
# Output: <outdir>/psi915-crash-<host>-<N|live>-<date>/ and its .tar.gz.
# Send the .tar.gz plus the serial console log of the boot that crashed.
#
# UNVERIFIED ON ILLUMOS (written without access to an illumos system).
#
set -u

. "$(dirname "$0")/lib.sh"

crashdir=
num=
live=0
outparent=/var/tmp
keepcore=0
tlimit=600

usage() { sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2; }

while getopts "d:n:Lo:KT:h" opt; do
	case $opt in
	d) crashdir=$OPTARG ;;
	n) num=$OPTARG ;;
	L) live=1 ;;
	o) outparent=$OPTARG ;;
	K) keepcore=1 ;;
	T) tlimit=$OPTARG ;;
	*) usage ;;
	esac
done

bu_have mdb || bu_die "mdb not found (run this on the illumos system)"
bu_is_root || bu_log "warning: not root; mdb -k and reading /var/crash usually need root"

if [ "$live" = 1 ]; then
	tag=live
else
	if [ -z "$crashdir" ]; then
		crashdir=$(dumpadm 2>/dev/null | sed -n 's/^ *Savecore directory: *//p' | awk '{ print $1 }')
		[ -n "$crashdir" ] || crashdir=/var/crash/$(bu_host)
	fi
	[ -d "$crashdir" ] || bu_die "no crash directory $crashdir (-d)"
	if [ -z "$num" ]; then
		# Two patterns: illumos /usr/bin/sed has no \| alternation.
		num=$( (ls "$crashdir" | sed -n 's/^vmdump\.\([0-9][0-9]*\)$/\1/p'
		    ls "$crashdir" | sed -n 's/^vmcore\.\([0-9][0-9]*\)$/\1/p') 2>/dev/null | sort -n | tail -1)
	fi
	[ -n "$num" ] || bu_die "no vmdump.N or vmcore.N in $crashdir; if the system rebooted after a panic, check 'dumpadm' and run 'savecore -v' first (it reads the dump device; see docs/14)"
	tag=$num
fi

out=$outparent/psi915-crash-$(bu_host)-$tag-$(bu_stamp)
mkdir -p "$out" || bu_die "cannot create $out"
bu_log "writing $out"

# Locate or expand the dump.
target=
if [ "$live" = 0 ]; then
	if [ -f "$crashdir/vmcore.$num" ] && [ -f "$crashdir/unix.$num" ]; then
		target="$crashdir/unix.$num $crashdir/vmcore.$num"
	elif [ -f "$crashdir/vmdump.$num" ]; then
		bu_have savecore || bu_die "savecore not found"
		mkdir -p "$out/core"
		bu_log "expanding $crashdir/vmdump.$num into $out/core (savecore -f)"
		df -k "$out" >"$out/df-before-expand.txt" 2>&1
		if ! savecore -v -f "$crashdir/vmdump.$num" "$out/core" >"$out/savecore.txt" 2>&1; then
			bu_log "savecore -f failed (see $out/savecore.txt); collecting what is possible"
		fi
		if [ -f "$out/core/vmcore.$num" ]; then
			target="$out/core/unix.$num $out/core/vmcore.$num"
		else
			# savecore names the output after its own bounds file.
			c=$(ls "$out/core" 2>/dev/null | sed -n 's/^vmcore\.\([0-9]*\)$/\1/p' | tail -1)
			[ -n "$c" ] && target="$out/core/unix.$c $out/core/vmcore.$c"
		fi
	fi
	[ -n "$target" ] || bu_log "no usable dump found; only system files are collected"
fi

# mdbrun name 'dcmds': run dcmds against the dump or live kernel.
mdbrun() {
	_n=$1; _c=$2
	{
		printf '# %s\n' "$_c"
		if [ "$live" = 1 ]; then
			if bu_have timeout; then
				printf '%s\n' "$_c" | timeout "$tlimit" mdb -k 2>&1
			else
				printf '%s\n' "$_c" | mdb -k 2>&1
			fi
		elif [ -n "$target" ]; then
			# shellcheck disable=SC2086
			if bu_have timeout; then
				printf '%s\n' "$_c" | timeout "$tlimit" mdb $target 2>&1
			else
				printf '%s\n' "$_c" | mdb $target 2>&1
			fi
		else
			printf '# skipped: no dump\n'
		fi
		printf '# exit status %s\n' "$?"
	} >"$out/mdb-$_n.txt" 2>&1
}

if [ "$live" = 1 ] || [ -n "$target" ]; then
	bu_log "running mdb dcmds (each in its own mdb run)"
	mdbrun status '::status'
	mdbrun panicinfo '::panicinfo'
	mdbrun msgbuf '::msgbuf -v'
	mdbrun stack '$C'
	mdbrun stack2 '::stack'
	mdbrun regs '$r'
	mdbrun cpuinfo '::cpuinfo -v'
	mdbrun modinfo '::modinfo'
	mdbrun stacks-psi915 '::stacks -m i915
::stacks -m linuxkpi
::stacks -m linuxkpi_drm
::stacks -m linuxkpi_gpl_g1'
	mdbrun stacks-all '::stacks'
	mdbrun interrupts '::interrupts -d'
	mdbrun prtconf '::prtconf'
	mdbrun tunables 'kmem_flags/X
moddebug/X
snooping/D
immu_running/D
immu_dvma_enable/D
immu_gfxdvma_enable/D
i915`psi915_nomodeset/D
i915`psi915_console_fallback/D
i915`psi915_enable_console/D
linuxkpi`linuxkpi_bug_panic/D
linuxkpi`linuxkpi_iommu_mapped/D
linuxkpi`linuxkpi_loglevel/D
linuxkpi_drm`__drm_debug/J'
	mdbrun memstat '::memstat'
	mdbrun kmastat '::kmastat'
	mdbrun kmem-verify '::kmem_verify'
	mdbrun findleaks '::findleaks -dv'
	mdbrun ps '::ps'
	mdbrun dtrace-state '::dtrace_state'
	# DTrace buffers of anonymous / running enablings (docs/14 S4: i915-probe.d
	# as an anonymous enabling survives into the dump).
	if [ -s "$out/mdb-dtrace-state.txt" ]; then
		for a in $(awk '/^ *[0-9a-f]+ / && $1 ~ /^[0-9a-f]+$/ && length($1) >= 8 { print $1 }' "$out/mdb-dtrace-state.txt"); do
			mdbrun "dtrace-$a" "$a::dtrace"
		done
	fi
fi

# System files (both cases).
bu_capture "$out" uname uname -a
bu_capture "$out" dumpadm dumpadm
bu_capture "$out" crashdir-ls ls -l "${crashdir:-/var/crash}"
bu_capture "$out" beadm beadm list
bu_capture "$out" modinfo-now modinfo
bu_capture "$out" fmdump-e sh -c 'fmdump -eV 2>&1 | tail -2000'
bu_capture "$out" fmadm fmadm faulty
bu_capture "$out" etc-system cat /etc/system
bu_capture "$out" driver-aliases sh -c "grep -n -i -e i915 -e lkpi /etc/driver_aliases"
bu_capture "$out" prtconf-D prtconf -D
for f in /var/adm/messages /var/adm/messages.0; do
	[ -r "$f" ] && tail -5000 "$f" >"$out/$(basename "$f").txt" 2>&1
done
if [ "$keepcore" = 1 ] && [ -n "$target" ]; then
	mkdir -p "$out/core"
	for f in $target; do
		[ "$(dirname "$f")" = "$out/core" ] || cp "$f" "$out/core/"
	done
elif [ -d "$out/core" ]; then
	# Expanded dump: keep it on disk, out of the tarball.
	mv "$out/core" "$out.core" && bu_log "expanded dump kept in $out.core (not in the tarball; -K to include it)"
fi

tgz=$(bu_tar "$out")
bu_log "done: $out"
[ -n "${tgz:-}" ] && bu_log "send back: $tgz (and the serial console log of the crashed boot)"
exit 0
