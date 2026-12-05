#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 The psi915 Authors. All rights reserved.
#
# console-setup.sh: PRINT setup notes for the serial console, the kmdb
# break sequence, crash dumps and remote syslog ("netconsole") for the
# laptop and the log host. Nothing is changed.
#
#   console-setup.sh [-p ttya|ttyb] [-B baud] [-H loghost] [-D /dev/ttyUSB0]
#
#   -p port     laptop serial port as illumos names it (default ttya = COM1)
#   -B baud     default 115200
#   -H host     log host name or address for syslog forwarding
#   -D device   serial device on the log host (default /dev/ttyUSB0)
#
# UNVERIFIED ON ILLUMOS (written without access to an illumos system).
#
set -u

. "$(dirname "$0")/lib.sh"

port=ttya
baud=115200
loghost=loghost
dev=/dev/ttyUSB0

while getopts "p:B:H:D:h" opt; do
	case $opt in
	p) port=$OPTARG ;;
	B) baud=$OPTARG ;;
	H) loghost=$OPTARG ;;
	D) dev=$OPTARG ;;
	*) sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2 ;;
	esac
done
case $port in ttya) term=terma ;; ttyb) term=termb ;; *) bu_die "-p ttya or ttyb" ;; esac

cat <<EOF
=== psi915 console and logging setup (printed only; UNVERIFIED) ===

--- 1. Cabling --------------------------------------------------------------
Laptop RS-232 port (Latitude 5420 Rugged, optional native serial; enable it in
the BIOS setup, note the I/O address: 0x3F8 = COM1 = $port when -p ttya)
  -> null-modem cable (or USB-serial adapter on the log host side)
  -> log host: the i7-11700K (primary) or the Pentium II (terminal only; its
     16550 UART handles $baud; if it drops characters use 38400 on both ends).

--- 2. Log host side (keep a log file of EVERY boot) ----------------------------
Linux/BSD log host:
  picocom -b $baud --logfile psi915-\$(date +%Y%m%d-%H%M%S).log $dev
  # or: screen -L -Logfile psi915.log $dev $baud
  # or: minicom -D $dev -b $baud -C psi915.log
  picocom: C-a C-\\ sends a BREAK (enters kmdb, see 4); C-a C-x quits.
illumos log host:  tip -$baud /dev/term/a   (~# sends a BREAK, ~. quits)
Pentium II as dumb terminal: any terminal program with capture to file,
  8N1, no flow control, $baud.

--- 3. Laptop: loader and kernel console -------------------------------------------
One-off, at the loader prompt (menu: "Escape to loader prompt"):
  set console=$port
  set $port-mode="$baud,8,n,1,-"
  boot -kv            # -k: load kmdb, -v: verbose (shows the KPI's info lines)
Persistent for one BE (file inside the BE: beadm mount <be> /mnt):
  /mnt/boot/loader.conf.local:
    console="$port"
    $port-mode="$baud,8,n,1,-"
    boot_kmdb="YES"
    boot_verbose="YES"
  (loader variable names from illumos loader.conf(5) as remembered: verify.
   If /boot is shared between BEs on this install, the setting applies to all.)
Framebuffer console with a serial login in addition (stage S4c/S5b):
  keep console=text (default), and enable a login on the serial port:
  svcadm enable svc:/system/console-login:$term
  Kernel messages then go to the screen only; follow them with
  tail -f /var/adm/messages over the serial login or ssh.

--- 4. kmdb ---------------------------------------------------------------------------------
Boot with -k (kmdb loaded, entered on panic) or -kd (stop at the first
instruction to set breakpoints). Enter kmdb on a running system:
  serial console: send BREAK (picocom C-a C-\\, tip ~#); if BREAK does not
  work, set KEYBOARD_ABORT=alternate in /etc/default/kbd, run kbd -i, and
  type <Return> ~ <Ctrl-B>
  framebuffer console with a PS/2-style keyboard: F1-A (L1-A)
Useful in kmdb: ::status, ::msgbuf, \$C, ::stacks -m i915, ::cpuinfo -v,
  :c (continue), \$<systemdump (panic and write a crash dump; the way out of
  a hang).

--- 5. Crash dumps ---------------------------------------------------------------------------
  dumpadm                       # check: dump device set, savecore enabled
  dumpadm -c curproc            # kernel + current process (default "kernel")
  dumpadm -y                    # run savecore on reboot
  swap -lh; zfs get volsize rpool/dump
A hard hang without kmdb: "set snooping = 1" in /etc/system makes the deadman
timer panic (and dump) if the clock interrupt stops for about 50 s; it does
not catch a hang with interrupts still running (use kmdb + \$<systemdump).
After the reboot: tools/bringup/collect-crash.sh

--- 6. "netconsole" ------------------------------------------------------------------------
illumos has no Linux-style netconsole: kernel messages leave the machine only
through the serial console or, once networking and syslogd run, through
syslog. Remote syslog to the log host (after boot only; early boot and panic
output need the serial console or the crash dump):
  laptop /etc/syslog.conf, fields separated by TABs:
    *.debug<TAB>@$loghost
  svcadm refresh svc:/system/system-log
  (kern.debug carries the "!"-prefixed log-only messages: KPI pr_debug,
   drm_dbg with linuxkpi_drm:__drm_debug set, lkpi_ktest suite results.)
  log host: rsyslog/syslog-ng listening on UDP 514, or for a quick look
    socat -u UDP-RECV:514 STDOUT | tee psi915-syslog.log
    (or: nc -lu 514 | tee psi915-syslog.log)
EOF
exit 0
