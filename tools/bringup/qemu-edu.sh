#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 The psi915 Authors. All rights reserved.
#
# qemu-edu.sh: print (default) or run the QEMU command line for the
# OpenIndiana dev VM with QEMU's "edu" PCI device (1234:11e8), used by the
# lkpi_toy test of docs/14 S2. Runs on the QEMU HOST (Linux or illumos with
# QEMU), not inside the VM.
#
#   qemu-edu.sh -i disk.qcow2 [-m MiB] [-c cpus] [-p sshport] [-n] [-x]
#
#   -i image   the OpenIndiana 2026.10 VM disk (qcow2)
#   -m MiB     memory (default 4096)
#   -c cpus    vCPUs (default 2; use >= 2 so cross-calls and per-CPU paths run)
#   -p port    host port forwarded to the guest's ssh (default 2222)
#   -n         no KVM (TCG; slow, for hosts without /dev/kvm)
#   -s         print the qemu-img snapshot commands to run first
#   -x         execute instead of printing
#
# Serial console of the guest on this terminal (QEMU monitor: C-a c).
# The guest must use the serial console (loader: set console=ttya) to see
# kernel messages here.
#
# UNVERIFIED: the QEMU options are standard (q35, AHCI disk, e1000 NIC,
# -device edu); the OpenIndiana side was not booted this way by the authors.
#
set -u

. "$(dirname "$0")/lib.sh"

img=
mem=4096
cpus=2
sshport=2222
kvm=1
snap=0
run=0

usage() { sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2; }

while getopts "i:m:c:p:nsxh" opt; do
	case $opt in
	i) img=$OPTARG ;;
	m) mem=$OPTARG ;;
	c) cpus=$OPTARG ;;
	p) sshport=$OPTARG ;;
	n) kvm=0 ;;
	s) snap=1 ;;
	x) run=1 ;;
	*) usage ;;
	esac
done
[ -n "$img" ] || usage

if [ "$kvm" = 1 ]; then accel="-accel kvm -cpu host"; else accel="-accel tcg -cpu max"; fi

if [ "$snap" = 1 ]; then
	echo "# before installing anything in the guest (rollback point):"
	echo "qemu-img snapshot -c pre-psi915 '$img'"
	echo "# roll back later (guest powered off):"
	echo "qemu-img snapshot -a pre-psi915 '$img'"
	echo "qemu-img snapshot -l '$img'"
fi

# shellcheck disable=SC2086
set -- qemu-system-x86_64 \
	-machine q35 $accel -smp "$cpus" -m "$mem" \
	-drive "file=$img,if=none,id=disk0,format=qcow2" \
	-device ahci,id=ahci0 -device ide-hd,drive=disk0,bus=ahci0.0 \
	-netdev "user,id=net0,hostfwd=tcp::$sshport-:22" \
	-device e1000,netdev=net0 \
	-device edu \
	-display none -serial mon:stdio

if [ "$run" = 1 ]; then
	bu_have qemu-system-x86_64 || bu_die "qemu-system-x86_64 not found"
	exec "$@"
fi
echo "# run on the QEMU host (add -x to this script to execute):"
printf '%s' "$1"; shift
for a in "$@"; do
	case $a in -*) printf ' \\\n    %s' "$a" ;; *) printf ' %s' "$a" ;; esac
done
printf '\n'
echo "# inside the guest: prtconf -pv | grep -i -e 'vendor-id: *00001234' -e 'device-id: *000011e8'"
echo "#                   prtconf -D | grep -i 11e8     (expect: pci1234,11e8 ... (driver not attached))"
exit 0
