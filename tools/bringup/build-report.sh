#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 The psi915 Authors. All rights reserved.
#
# build-report.sh: build every psi915 kernel module on illumos and write a
# report to send back (docs/14 S1 and S3): toolchain versions, the full
# build log, warnings grouped by flag and by module, errors, module sizes and
# the modcheck.sh static checks.
#
#   build-report.sh [-d] [-j N] [-o outdir] [-n] [-k] [-- make variables]
#
#   -d        DEBUG build (debug64); default non-DEBUG (obj64)
#   -j N      parallel jobs per module (default 1: readable logs)
#   -o dir    parent directory of the report (default /var/tmp)
#   -n        print the build commands only (gmake -n is NOT run)
#   -k        pass -k to modcheck.sh (resolve undefined symbols against the
#             running kernel; run on the system the modules are for)
#   make variables after --, e.g. -- CC=/usr/gcc/13/bin/gcc LD_KMOD_TYPE=-r
#
# Writes only inside the source tree's build/*/obj64|debug64 (the build
# itself) and the report directory.
# UNVERIFIED ON ILLUMOS (written without access to an illumos system).
#
set -u

. "$(dirname "$0")/lib.sh"

debug=0
jobs=1
outparent=/var/tmp
printonly=0
ksyms=

usage() { sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2; }

while getopts "dj:o:nkh" opt; do
	case $opt in
	d) debug=1 ;;
	j) jobs=$OPTARG ;;
	o) outparent=$OPTARG ;;
	n) printonly=1 ;;
	k) ksyms=-k ;;
	*) usage ;;
	esac
done
shift $((OPTIND - 1))
[ "${1:-}" = -- ] && shift

if [ "$debug" = 1 ]; then objdir=debug64; dflag=DEBUG=1; else objdir=obj64; dflag=DEBUG=0; fi
if bu_have gmake; then MAKE=gmake; else MAKE=make; fi

if [ "$printonly" = 1 ]; then
	echo "cd $bu_top"
	echo "scripts/build-gfx.sh all $dflag -j$jobs $*"
	echo "$MAKE -C build/lkpi_ktest all $dflag $*"
	echo "$MAKE -C build/lkpi_toy all $dflag $*"
	echo "tools/bringup/modcheck.sh -o $objdir $ksyms"
	exit 0
fi

bu_is_illumos || bu_log "warning: not illumos; the kmod build only works there (use 'make check-kmod' elsewhere)"
out=$outparent/psi915-build-$(bu_host)-$objdir-$(bu_stamp)
mkdir -p "$out" || bu_die "cannot create $out"
bu_log "writing $out"

{
	echo "### uname -a"; uname -a
	echo "### release"; head -3 /etc/release 2>/dev/null
	echo "### source"; git -C "$bu_top" log -1 --format='%H %cd %s' 2>&1
	git -C "$bu_top" status --short 2>&1 | head -30
	echo "### gcc"; ${CC:-gcc} -v 2>&1
	echo "### $MAKE"; $MAKE --version 2>&1 | head -1
	echo "### ld"; /usr/bin/ld -V 2>&1
	echo "### ctf"; ls -l /opt/onbld/bin/i386/ctfconvert /usr/bin/ctfconvert 2>&1
	echo "### make variables: $dflag $*"
} >"$out/toolchain.txt" 2>&1

rc=0
(cd "$bu_top" && sh scripts/build-gfx.sh all "$dflag" "-j$jobs" "$@") >"$out/build-gfx.log" 2>&1 || rc=1
for m in lkpi_ktest lkpi_toy; do
	$MAKE -C "$bu_top/build/$m" all "$dflag" "$@" >"$out/build-$m.log" 2>&1 || rc=1
done
bu_log "build finished, status $rc"

cat "$out"/build-*.log >"$out/all.log"
{
	echo "### build status: $rc (0 = every module built)"
	echo "### errors (first 60)"
	grep -n -e ' error: ' -e 'Error [0-9]' -e '^ld: fatal' -e 'undefined reference' "$out/all.log" | head -60
	echo "### warnings by flag"
	sed -n 's/.* warning: .*\[\(-W[^]]*\)\]$/\1/p' "$out/all.log" | sort | uniq -c | sort -rn
	echo "### warnings by module (== header lines of build-gfx.sh)"
	awk '/^== / { m = $2 } / warning: / { n[m]++ } END { for (k in n) print n[k], k }' "$out/build-gfx.log" | sort -rn
	echo "### warnings in psi915's own code (src/ drmglue/ drm_bsd/ drivers/ build/), first 100"
	grep ' warning: ' "$out/all.log" | grep -e '/src/' -e 'drmglue/' -e 'drm_bsd/' -e 'drivers/' -e '/build/' | head -100
	echo "### ctfconvert / ctfmerge messages (first 40)"
	grep -i -e 'ctfconvert.*:' -e 'ctfmerge.*:' -e 'CTF' "$out/all.log" | head -40
	echo "### linker messages (first 40)"
	grep -e '^ld: ' -e 'ld: warning' "$out/all.log" | head -40
	echo "### modules"
	for p in linuxkpi:linuxkpi linuxkpi_gpl_g1:linuxkpi_gpl_g1 drm:linuxkpi_drm \
	    linuxkpi_gpl_g2:linuxkpi_gpl_g2 i915:i915 lkpi_ktest:lkpi_ktest lkpi_toy:lkpi_toy; do
		f=$bu_top/build/${p%%:*}/$objdir/${p#*:}
		if [ -f "$f" ]; then ls -l "$f"; else echo "MISSING $f"; fi
	done
	[ -f "$bu_top/build/i915/$objdir/i915" ] && $MAKE -C "$bu_top/build/i915" sizecheck "$dflag" 2>&1 | tail -20
} >"$out/SUMMARY.txt" 2>&1

sh "$(dirname "$0")/modcheck.sh" -o "$objdir" $ksyms -O "$out/modcheck.txt" >/dev/null 2>&1

tgz=$(bu_tar "$out")
bu_log "summary: $out/SUMMARY.txt"
[ -n "${tgz:-}" ] && bu_log "send back: $tgz"
exit $rc
