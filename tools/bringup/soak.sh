#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 The psi915 Authors. All rights reserved.
#
# soak.sh: repeatable stability runs for docs/14 S2/S3 (module load/unload
# cycles in the VM) and S7 (monitoring while a workload repeats).
#
#   soak.sh -M modcycle [-n count] [-k] [-x]
#       modload and modunload linuxkpi, linuxkpi_gpl_g1, linuxkpi_drm,
#       linuxkpi_gpl_g2 (in order; unload in reverse) count times (default
#       20). -k: also load/unload lkpi_ktest from the build tree each cycle.
#       Prints the commands unless -x is given. VM ONLY: refuses when i915
#       is loaded.
#   soak.sh -M monitor [-i secs] [-d secs] [-o outdir]
#       snapshot memory, KPI kmem caches, interrupts and load every -i
#       seconds (default 60) for -d seconds (default 3600); read-only.
#   soak.sh -M client -C 'command' [-n count] [-i secs] [-o outdir]
#       run 'command' count times (e.g. 'timeout 60 /opt/psi915/bin/kmscube
#       -D /dev/dri/card0'), with a monitor snapshot after each run, and
#       record exit status and duration.
#
# Results: <outdir>/psi915-soak-<host>-<mode>-<date>/ (default /var/tmp).
# UNVERIFIED ON ILLUMOS (written without access to an illumos system).
#
set -u

. "$(dirname "$0")/lib.sh"

mode=
count=20
ktest=0
run=0
ivl=60
dur=3600
outparent=/var/tmp
cmd=

usage() { sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2; }

while getopts "M:n:kxi:d:o:C:h" opt; do
	case $opt in
	M) mode=$OPTARG ;;
	n) count=$OPTARG ;;
	k) ktest=1 ;;
	x) run=1 ;;
	i) ivl=$OPTARG ;;
	d) dur=$OPTARG ;;
	o) outparent=$OPTARG ;;
	C) cmd=$OPTARG ;;
	*) usage ;;
	esac
done
case $mode in modcycle|monitor|client) ;; *) usage ;; esac

epoch() { _v=$(date '+%s' 2>/dev/null); case $_v in ''|*[!0-9]*) _v=0 ;; esac; echo "$_v"; }

modid() { modinfo 2>/dev/null | awk -v m="$1" '$6 == m { print $1; exit }'; }

snapshot() {	# snapshot dir label
	_f=$1/snap-$2.txt
	{
		echo "### $2 $(date)"
		uptime
		echo "### vmstat"; vmstat 1 2 2>&1 | tail -1
		echo "### freemem (pages)"; kstat -p unix:0:system_pages:freemem 2>&1
		echo "### kmastat (psi915 caches and totals)"
		if bu_is_root; then
			echo ::kmastat | mdb -k 2>&1 | grep -i -e lkpi -e linuxkpi -e drm -e i915 -e '^Total' -e 'kmem_alloc_' | head -80
			echo "### memstat"; echo ::memstat | mdb -k 2>&1
		fi
		echo "### intrstat"; intrstat 2 1 2>&1 | grep -i -e i915 -e lkpi -e device | head -20
		echo "### modinfo"; modinfo 2>/dev/null | grep -i -e linuxkpi -e i915 -e lkpi
		echo "### last kernel messages"; tail -20 /var/adm/messages 2>&1
	} >"$_f" 2>&1
}

mkout() {
	out=$outparent/psi915-soak-$(bu_host)-$mode-$(bu_stamp)
	mkdir -p "$out" || bu_die "cannot create $out"
	bu_log "writing $out"
}

case $mode in
modcycle)
	if [ -n "$(modid i915)" ]; then
		bu_die "i915 is loaded: modcycle is for the VM (S2/S3) only"
	fi
	mods="linuxkpi linuxkpi_gpl_g1 linuxkpi_drm linuxkpi_gpl_g2"
	kt=$bu_top/build/lkpi_ktest/debug64/lkpi_ktest
	[ -e "$kt" ] || kt=$bu_top/build/lkpi_ktest/obj64/lkpi_ktest
	if [ "$run" = 0 ]; then
		echo "# soak.sh -M modcycle: commands per cycle (add -x to run $count cycles):"
		for m in $mods; do echo "modload /usr/kernel/misc/amd64/$m"; done
		[ "$ktest" = 1 ] && echo "modload $kt ; modunload -i <lkpi_ktest id>"
		echo "modinfo | grep -e linuxkpi -e lkpi"
		for m in linuxkpi_gpl_g2 linuxkpi_drm linuxkpi_gpl_g1 linuxkpi; do
			echo "modunload -i <id of $m from modinfo>"
		done
		echo "# afterwards: echo '::findleaks -dv' | mdb -k ; echo ::kmem_verify | mdb -k"
		exit 0
	fi
	bu_is_root || bu_die "modcycle -x needs root"
	mkout
	snapshot "$out" before
	i=1; bad=0
	while [ "$i" -le "$count" ]; do
		for m in $mods; do
			if ! modload "/usr/kernel/misc/amd64/$m" >>"$out/cycle.log" 2>&1; then
				echo "cycle $i: modload $m FAILED" | tee -a "$out/cycle.log"; bad=1; break
			fi
		done
		if [ "$bad" = 0 ] && [ "$ktest" = 1 ]; then
			if modload "$kt" >>"$out/cycle.log" 2>&1; then
				modunload -i "$(modid lkpi_ktest)" >>"$out/cycle.log" 2>&1
			else
				echo "cycle $i: lkpi_ktest modload FAILED (a suite failed: see /var/adm/messages)" | tee -a "$out/cycle.log"; bad=1
			fi
		fi
		for m in linuxkpi_gpl_g2 linuxkpi_drm linuxkpi_gpl_g1 linuxkpi; do
			id=$(modid "$m")
			[ -n "$id" ] || continue
			if ! modunload -i "$id" >>"$out/cycle.log" 2>&1; then
				echo "cycle $i: modunload $m (id $id) FAILED" | tee -a "$out/cycle.log"; bad=1
			fi
		done
		[ "$bad" = 1 ] && break
		echo "cycle $i ok $(date)" >>"$out/cycle.log"
		i=$((i + 1))
	done
	snapshot "$out" after
	echo '::findleaks -dv' | mdb -k >"$out/findleaks.txt" 2>&1
	echo '::kmem_verify' | mdb -k >"$out/kmem_verify.txt" 2>&1
	tail -200 /var/adm/messages >"$out/messages.txt" 2>&1
	bu_log "cycles completed: $((i - 1)) of $count$([ "$bad" = 1 ] && echo ', STOPPED ON FAILURE')"
	;;
monitor)
	mkout
	t=0
	while [ "$t" -le "$dur" ]; do
		snapshot "$out" "$(printf '%06d' "$t")"
		sleep "$ivl"
		t=$((t + ivl))
	done
	;;
client)
	[ -n "$cmd" ] || usage
	mkout
	snapshot "$out" before
	i=1
	while [ "$i" -le "$count" ]; do
		s=$(epoch)
		sh -c "$cmd" >"$out/run-$i.log" 2>&1
		rc=$?
		e=$(epoch)
		echo "run $i exit $rc duration $((e - s)) s $(date)" | tee -a "$out/runs.txt"
		snapshot "$out" "run-$i"
		sleep "$ivl"
		i=$((i + 1))
	done
	;;
esac
tgz=$(bu_tar "$out")
[ -n "${tgz:-}" ] && bu_log "send back: $tgz"
exit 0
