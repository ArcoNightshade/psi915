#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 The psi915 Authors. All rights reserved.
#
# modcheck.sh: static checks on the built kernel modules before the first
# modload (docs/14 S1 and S3). Catches in advance what krtld would report as
# "undefined symbol" or a relocation error.
#
#   modcheck.sh [-o obj64|debug64] [-k] [-m module] [-O outfile]
#
#   -o dir     object directory (default obj64)
#   -k         resolve each module's remaining undefined symbols against the
#              running kernel's symbol table (/dev/ksyms: every loaded
#              module). Symbols of illumos modules that are not loaded yet
#              (misc/acpica, misc/gfx_private, drv/rootnex) show as missing
#              until they are; the report names them separately.
#   -m module  only this module (linuxkpi, linuxkpi_gpl_g1, linuxkpi_drm,
#              linuxkpi_gpl_g2, i915, lkpi_ktest, lkpi_toy)
#   -O file    also write the report to file
#
# Per module: ELF type, size, DT_NEEDED entries, CTF presence, relocation
# types in loadable sections (krtld on amd64 handles R_AMD64_64, PC32,
# PLT32, 32S; R_AMD64_32 truncates kernel addresses; GOT/TLS types are not
# supported), undefined symbols not provided by the psi915 modules it
# depends on.
#
# Read-only. Uses elfdump (illumos) or readelf/nm (GNU binutils) as found.
# UNVERIFIED ON ILLUMOS (written without access to an illumos system).
#
set -u

. "$(dirname "$0")/lib.sh"

objdir=obj64
useksyms=0
only=
outfile=

usage() { sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2; }

while getopts "o:km:O:h" opt; do
	case $opt in
	o) objdir=$OPTARG ;;
	k) useksyms=1 ;;
	m) only=$OPTARG ;;
	O) outfile=$OPTARG ;;
	*) usage ;;
	esac
done
case $objdir in obj64|debug64) ;; *) usage ;; esac

tmp=${TMPDIR:-/tmp}/psi915-modcheck.$$
mkdir -p "$tmp" || bu_die "cannot create $tmp"
trap 'rm -rf "$tmp"' EXIT INT TERM

# module:builddir pairs, in load order.
mods="linuxkpi:linuxkpi linuxkpi_gpl_g1:linuxkpi_gpl_g1 linuxkpi_drm:drm \
linuxkpi_gpl_g2:linuxkpi_gpl_g2 i915:i915 lkpi_ktest:lkpi_ktest lkpi_toy:lkpi_toy"

modpath() {
	for p in $mods; do
		[ "${p%%:*}" = "$1" ] && { echo "$bu_top/build/${p#*:}/$objdir/$1"; return; }
	done
}

# Undefined / defined global symbols, one per line.
syms_undef() {
	if bu_have elfdump; then
		elfdump -s -N .symtab "$1" 2>/dev/null | awk '/ UNDEF / && NF >= 9 { print $NF }'
	else
		nm -u "$1" 2>/dev/null | awk '{ print $NF }'
	fi | sort -u
}
syms_def() {
	if bu_have elfdump; then
		elfdump -s "$1" 2>/dev/null | awk '($0 ~ / GLOB / || $0 ~ / WEAK /) && $0 !~ / UNDEF / && NF >= 9 { print $NF }'
	else
		nm -g --defined-only "$1" 2>/dev/null | awk '{ print $NF }'
	fi | sort -u
}
needed() {
	if bu_have elfdump; then
		elfdump -d "$1" 2>/dev/null | awk '$2 == "NEEDED" { print $NF }'
	else
		readelf -d "$1" 2>/dev/null | sed -n 's/.*(NEEDED).*\[\(.*\)\].*/\1/p'
	fi
}
sections() {
	if bu_have elfdump; then
		elfdump -c "$1" 2>/dev/null | sed -n 's/^Section Header\[[0-9]*\]: *sh_name: *//p'
	else
		readelf -S -W "$1" 2>/dev/null | sed -n 's/^ *\[ *[0-9]*\] \([^ ]*\) .*/\1/p'
	fi
}
# "relsection type" pairs for every relocation entry.
reltypes() {
	if bu_have elfdump; then
		elfdump -r "$1" 2>/dev/null | awk '
			/Relocation Section:/ { s = $NF; next }
			$1 ~ /^R_/ { print s, $1 }'
	else
		readelf -r -W "$1" 2>/dev/null | awk '
			/^Relocation section/ { s = $3; gsub(/\047/, "", s); next }
			$3 ~ /^R_/ { print s, $3 }'
	fi
}

if [ "$useksyms" = 1 ]; then
	if [ -r /dev/ksyms ]; then
		syms_def /dev/ksyms >"$tmp/ksyms" 2>/dev/null
		[ -s "$tmp/ksyms" ] || { nm /dev/ksyms 2>/dev/null | awk '{ print $NF }' | sort -u >"$tmp/ksyms"; }
		bu_log "/dev/ksyms: $(wc -l <"$tmp/ksyms" | tr -d ' ') symbols"
	else
		bu_log "warning: /dev/ksyms not readable; -k ignored"
		useksyms=0
	fi
fi

report() {
	m=$1; f=$(modpath "$m")
	echo "== $m ($f)"
	if [ ! -s "$f" ]; then
		echo "   MISSING (not built)"
		return 1
	fi
	rc=0
	echo "   file: $(file "$f" 2>/dev/null | sed 's/^[^:]*: *//')"
	echo "   size: $(ls -l "$f" | awk '{ print $5 }') bytes"
	nd=$(needed "$f" | tr '\n' ' ')
	echo "   DT_NEEDED: ${nd:-none}"
	if sections "$f" | grep -q -i -e SUNW_ctf -e '^\.ctf'; then
		echo "   CTF: present"
	else
		echo "   CTF: absent (no ctfconvert, or ctfconvert failed: mdb ::print / DTrace types unavailable)"
	fi
	reltypes "$f" >"$tmp/rel"
	awk '
		$1 ~ /debug|SUNW_ctf|\.ctf|comment|note/ { next }
		{ n[$2]++ }
		END { for (t in n) printf "   reloc %s %d\n", t, n[t] }' "$tmp/rel" | sort
	bad=$(awk '
		$1 ~ /debug|SUNW_ctf|\.ctf|comment|note/ { next }
		$2 !~ /^R_(AMD64|X86_64)_(64|PC32|PLT32|32S|NONE)$/ { print $1 "/" $2 }' "$tmp/rel" | sort | uniq -c)
	if [ -n "$bad" ]; then
		echo "   FAIL relocation types krtld may not handle in loadable sections:"
		echo "$bad" | sed 's/^/     /'
		rc=1
	fi
	# Undefined symbols minus those provided by psi915 modules in DT_NEEDED.
	syms_undef "$f" >"$tmp/u"
	: >"$tmp/prov"
	for d in $nd; do
		dm=${d##*/}
		dp=$(modpath "$dm")
		[ -n "$dp" ] && [ -s "$dp" ] && syms_def "$dp" >>"$tmp/prov"
	done
	sort -u "$tmp/prov" -o "$tmp/prov"
	comm -23 "$tmp/u" "$tmp/prov" >"$tmp/rest"
	echo "   undefined: $(wc -l <"$tmp/u" | tr -d ' ') total, $(wc -l <"$tmp/rest" | tr -d ' ') not provided by psi915 dependencies"
	if [ "$useksyms" = 1 ]; then
		comm -23 "$tmp/rest" "$tmp/ksyms" >"$tmp/miss"
		nmiss=$(wc -l <"$tmp/miss" | tr -d ' ')
		if [ "$nmiss" -gt 0 ]; then
			echo "   $nmiss symbols not in the running kernel (/dev/ksyms). Expected only for"
			echo "   modules in DT_NEEDED that are not loaded yet (AcpiXxx/acpi_* -> misc/acpica,"
			echo "   gfxp_* -> misc/gfx_private, immu_* -> drv/rootnex is always loaded):"
			sed 's/^/     /' "$tmp/miss"
			grep -v -e '^Acpi' -e '^acpi' -e '^gfxp_' "$tmp/miss" >/dev/null && rc=1
		else
			echo "   all remaining undefined symbols resolve in the running kernel"
		fi
	fi
	return $rc
}

{
	echo "psi915 modcheck $(date) host $(bu_host) objdir $objdir"
	[ -d "$bu_top/.git" ] || [ -f "$bu_top/.git" ] && \
	    echo "source $(git -C "$bu_top" describe --always --dirty 2>/dev/null)"
	total=0
	for p in $mods; do
		m=${p%%:*}
		[ -n "$only" ] && [ "$only" != "$m" ] && continue
		report "$m" || total=1
	done
	echo "== result: $([ "$total" = 0 ] && echo OK || echo 'PROBLEMS (see FAIL/MISSING above)')"
} | if [ -n "$outfile" ]; then tee "$outfile"; else cat; fi
exit 0
