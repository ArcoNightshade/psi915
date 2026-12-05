#!/bin/sh
#
# SPDX-License-Identifier: BSD-2-Clause
# Copyright (c) 2026 The psi915 Authors. All rights reserved.
#
# be-plan.sh: PRINT (never run) the command sequence that prepares a test
# boot environment for one laptop stage of docs/14, or the recovery steps.
# Review the output, then type or paste the commands yourself.
#
#   be-plan.sh -s s4a|s4b|s4c|s5a|s5b [-b bename] [-m mnt] [-o obj64|debug64]
#   be-plan.sh -r [-b bename] [-m mnt]
#
#   -s step   s4a: modules in the BE, i915 NOT registered (run-time modload
#                  without a device)
#             s4b: i915 registered for pci8086,5917, console-only
#                  (psi915_nomodeset=1), kernel console on serial
#             s4c: as s4b, framebuffer console (i915 is the console device)
#             s5a: modeset enabled, GPU outside the IOMMU, serial console
#             s5b: as s5a, framebuffer console
#   -b name   test BE name (default psi915-<step>)
#   -m dir    mount point (default /mnt)
#   -o dir    object directory (default debug64 for bring-up)
#   -r        print the recovery plan instead
#
# Nothing is executed: this script only writes text to stdout.
# UNVERIFIED ON ILLUMOS (written without access to an illumos system).
#
set -u

. "$(dirname "$0")/lib.sh"

step=
be=
mnt=/mnt
objdir=debug64
recovery=0

usage() { sed -n '2,/^set -u/p' "$0" | sed '$d; s/^# \{0,1\}//' >&2; exit 2; }

while getopts "s:b:m:o:rh" opt; do
	case $opt in
	s) step=$OPTARG ;;
	b) be=$OPTARG ;;
	m) mnt=$OPTARG ;;
	o) objdir=$OPTARG ;;
	r) recovery=1 ;;
	*) usage ;;
	esac
done
[ "$recovery" = 1 ] || case $step in s4a|s4b|s4c|s5a|s5b) ;; *) usage ;; esac
case $objdir in obj64|debug64) ;; *) usage ;; esac
[ -n "$be" ] || be=psi915-${step:-s4b}
top=${bu_top:-<psi915 checkout>}
cur=$(beadm list -H 2>/dev/null | awk -F';' '$3 ~ /N/ { print $1 }')
[ -n "$cur" ] || cur="<the BE you booted, see beadm list>"

if [ "$recovery" = 1 ]; then
	cat <<EOF
# ---- psi915 recovery plan (printed by be-plan.sh -r; nothing was run) ----
# Known-good BE: $cur      Test BE: $be
#
# 1. Hang or panic loop while booting the test BE:
#    Power off (hold the power button). If the test BE was activated with
#    "beadm activate -t" (temporary), the next boot uses the previous BE
#    automatically. Otherwise, in the loader menu choose "Boot Environments"
#    (or the BE selection entry) and pick: $cur
#
# 2. Boot the test BE but keep i915 off the GPU, without editing files
#    (loader prompt: menu option "Escape to loader prompt"):
#      boot -a
#    The kernel then asks for the module search path; answer
#      /platform/i86pc/kernel /kernel
#    (drops /usr/kernel, where every psi915 module lives), accept the other
#    defaults. i915 cannot load, nothing binds the GPU (the i915 alias still
#    blocks vgatext): no framebuffer console, use the serial console or ssh.
#    The prompt texts are from illumos source as remembered: verify.
#
# 3. Boot the test BE console-only: psi915_nomodeset is an /etc/system
#    tunable of the i915 module (-B psi915_nomodeset=1 is NOT implemented,
#    docs/14 R-BR1). Options:
#    a) kmdb (loader prompt): boot -kd ; at the kmdb prompt:
#         ::bp i915\`psi915_i915_init
#         :c
#       when the breakpoint hits (i915 loaded, before its init ran):
#         i915\`psi915_nomodeset/W 1
#         :c
#    b) from the known-good BE, add the line to the test BE (step 5).
#
# 4. Keep i915 from loading in the test BE persistently:
#      beadm mount $be $mnt
#      echo 'exclude: drv/i915' >> $mnt/etc/system
#      bootadm update-archive -R $mnt
#      beadm umount $be
#    Undo by deleting that line (then update-archive again).
#
# 5. Console-only instead of excluded:
#      beadm mount $be $mnt
#      echo 'set i915:psi915_nomodeset = 1' >> $mnt/etc/system
#      bootadm update-archive -R $mnt
#      beadm umount $be
#
# 6. Remove psi915 from the test BE offline (from the known-good BE):
#      beadm mount $be $mnt
#      rem_drv -b $mnt i915
#      mkdir -p /var/tmp/psi915-removed
#      mv $mnt/usr/kernel/drv/amd64/i915 $mnt/usr/kernel/drv/i915.conf \\
#         $mnt/usr/kernel/misc/amd64/linuxkpi* /var/tmp/psi915-removed/
#      bootadm update-archive -R $mnt
#      beadm umount $be
#    Or drop the whole test BE: beadm destroy $be  (irreversible)
#
# 7. Nothing boots from the external SSD: boot a Tribblix/OpenIndiana live
#    USB, then
#      zpool import -N -R /a rpool        (pool name: see zpool import)
#      zfs mount rpool/ROOT/$be
#      rem_drv -b /a i915 ; bootadm update-archive -R /a
#      zpool export rpool
#    Removing the external SSD leaves the laptop's internal OS untouched.
#
# 8. After any recovery boot: save the evidence before retrying:
#      tools/bringup/collect-crash.sh        (if a dump was written)
#      the serial console log of the failed boot
EOF
	exit 0
fi

serial=1
modeset=0
register=1
case $step in
s4a) register=0 ;;
s4b) ;;
s4c) serial=0 ;;
s5a) modeset=1 ;;
s5b) modeset=1; serial=0 ;;
esac

cat <<EOF
# ---- psi915 test BE plan for step $step (printed by be-plan.sh; nothing was run) ----
# Booted (known-good) BE: $cur    Test BE: $be    objdir: $objdir
# Run as root on the laptop (Tribblix), from $top,
# while booted into the KNOWN-GOOD BE (beadm create clones the booted BE).
# UNVERIFIED: check each command's output before the next one.

tools/bringup/check-env.sh -s s3 -o $objdir        # modules built (on this system)
beadm create $be
beadm mount $be $mnt
scripts/install-all.sh -n -R $mnt -o $objdir       # dry run: review
scripts/install-all.sh -R $mnt -o $objdir          # modules, i915.conf, firmware
EOF

if [ "$register" = 1 ]; then
	cat <<EOF
scripts/install-all.sh -d -R $mnt                  # prints the add_drv line; expected:
add_drv -b $mnt -n -v -m 'card* 0600 root sys,renderD* 0666 root sys,text-* 0600 root sys' -i '"pci8086,5917"' i915
grep -q 'ddi_display:drm' $mnt/etc/devlink.tab || printf 'type=ddi_display:drm\tdri/\\\\M0\n' >> $mnt/etc/devlink.tab
EOF
fi

echo "cp $mnt/etc/system $mnt/etc/system.pre-psi915            # keep a copy"
echo "cat >> $mnt/etc/system <<'EOT'"
echo "* psi915 bring-up ($step) begin"
echo "set snooping = 1"
echo "set moddebug = 0x80000000"
echo "set linuxkpi:linuxkpi_bug_panic = 1"
if [ "$modeset" = 0 ]; then
	echo "set i915:psi915_nomodeset = 1"
else
	echo "set rootnex:immu_gfxdvma_enable = 0"
	echo "set linuxkpi_drm:__drm_debug = 0x1e"
fi
echo "* psi915 bring-up ($step) end"
echo "EOT"

cat <<EOF
bootadm update-archive -R $mnt
tools/bringup/check-env.sh -s ${step%?} -R $mnt -o $objdir
beadm umount $be
beadm activate -t $be        # next boot only; if -t is unknown, pick $be in the loader menu instead
EOF

if [ "$serial" = 1 ]; then
	cat <<EOF
# At the loader prompt of the next boot (serial console, verbose, kmdb loaded):
#   set console=ttya
#   set ttya-mode="115200,8,n,1,-"
#   boot -kv
EOF
else
	cat <<EOF
# At the loader prompt of the next boot (framebuffer console = i915's text-0
# minor; serial login via console-login:terma, see console-setup.sh):
#   boot -kv
EOF
fi
[ "$modeset" = 1 ] && echo "# (/etc/system above already sets rootnex:immu_gfxdvma_enable = 0; the one-off alternative is boot -kv -B immu-gfxdvma-enable=false)"
[ "$register" = 0 ] && cat <<EOF
# After boot (i915 not registered, nothing binds the GPU):
#   modload /usr/kernel/misc/amd64/linuxkpi ... (docs/14 S4a)
EOF
echo "# Recovery: tools/bringup/be-plan.sh -r -b $be"
exit 0
