# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 The psi915 Authors. All rights reserved.
#
# Shared helpers for tools/bringup/*.sh. Sourced, not executed.
# POSIX sh (illumos /bin/sh is ksh93; also dash and bash --posix).
#
# UNVERIFIED ON ILLUMOS: written in a Linux container without illumos.
# Every command name, option and output format used by these scripts is
# taken from illumos documentation and source as remembered, not from a run.
#

bu_prog=${0##*/}
bu_top=$(cd "$(dirname "$0")/../.." 2>/dev/null && pwd)

bu_log() { printf '%s: %s\n' "$bu_prog" "$*" >&2; }
bu_die() { bu_log "$*"; exit 2; }

# bu_have cmd: true if cmd is on PATH.
bu_have() { command -v "$1" >/dev/null 2>&1; }

bu_is_illumos() { [ "$(uname -s 2>/dev/null)" = SunOS ]; }

bu_is_root() { [ "$(id -u 2>/dev/null)" = 0 ] || \
    [ "$(/usr/xpg4/bin/id -u 2>/dev/null)" = 0 ]; }

bu_stamp() { date '+%Y%m%d-%H%M%S'; }

bu_host() { uname -n 2>/dev/null || echo unknown; }

# bu_capture outdir name cmd...: run a read-only command, save stdout and
# stderr to outdir/name.txt with the command line as a header. Never fails.
bu_capture() {
	_d=$1; _n=$2; shift 2
	{
		printf '# %s\n' "$*"
		printf '# captured %s on %s\n' "$(date)" "$(bu_host)"
		if bu_have "$1" || [ -x "$1" ]; then
			"$@" 2>&1
			printf '# exit status %s\n' "$?"
		else
			printf '# command not found: %s\n' "$1"
		fi
	} >"$_d/$_n.txt" 2>&1
	return 0
}

# bu_mdbk outdir name 'dcmds': run dcmds through mdb -k (read-only use of the
# live kernel, needs root). Never fails.
bu_mdbk() {
	_d=$1; _n=$2; _c=$3
	{
		printf '# mdb -k <<< %s\n' "$_c"
		if bu_is_root && bu_have mdb; then
			printf '%s\n' "$_c" | mdb -k 2>&1
		else
			printf '# skipped: needs root and mdb\n'
		fi
	} >"$_d/$_n.txt" 2>&1
	return 0
}

# bu_mdb_val 'symbol/D': print the value mdb -k reports for one variable,
# or nothing. Example: bu_mdb_val immu_running/D -> "1".
bu_mdb_val() {
	bu_is_root && bu_have mdb || return 0
	printf '%s\n' "$1" | mdb -k 2>/dev/null | \
	    awk 'NF >= 2 && $1 ~ /:$/ { v = $2 } END { if (v != "") print v }'
}

# bu_tar outdir: pack outdir into outdir.tar.gz next to it, print the path.
bu_tar() {
	_p=$(dirname "$1"); _b=$(basename "$1")
	if (cd "$_p" && tar cf - "$_b" | gzip -c >"$_b.tar.gz"); then
		printf '%s\n' "$_p/$_b.tar.gz"
	else
		bu_log "tar/gzip failed; send the directory $1 instead"
	fi
}
