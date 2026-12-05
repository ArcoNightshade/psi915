#!/usr/sbin/dtrace -Zqs
/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 The psi915 Authors. All rights reserved.
 *
 * lkpi-errno.d: find the first function that returned a Linux error code
 * (-1 .. -133, i.e. -EPERM .. -EHWPOISON) in the psi915 modules. Prints the
 * first 300 occurrences with a timestamp and a kernel stack for the first
 * 20, then a per-function summary at exit.
 *
 *   dtrace -Zqs lkpi-errno.d          (^C to stop)
 *   dtrace -A -Zqs lkpi-errno.d       (anonymous, for boot-time attach;
 *                                      dtrace -ae after boot)
 *
 * Noise: fbt return probes fire for every function, including void and
 * pointer-returning ones whose %rax happens to hold a small negative value,
 * and for functions where an error return is normal (trylock, -EAGAIN
 * polls, -ENOENT lookups, -EPROBE_DEFER). Read the list in time order and
 * look for the first error that propagates up the probe path (the same
 * value returned by a caller of the previous entry).
 *
 * Linux errno values that matter in probe: -12 ENOMEM, -19 ENODEV,
 * -22 EINVAL, -5 EIO, -110 ETIMEDOUT, -28 ENOSPC (no MSI vector),
 * -2 ENOENT (firmware), -517 is EPROBE_DEFER (outside the range on purpose).
 *
 * UNVERIFIED ON ILLUMOS.
 */
#pragma D option quiet
#pragma D option bufsize=8m
#pragma D option aggsize=4m

int n;

fbt:linuxkpi::return,
fbt:linuxkpi_gpl_g1::return,
fbt:linuxkpi_drm::return,
fbt:linuxkpi_gpl_g2::return,
fbt:i915::return
/(int)arg1 < 0 && (int)arg1 >= -133/
{
	@err[probemod, probefunc, (int)arg1] = count();
}

fbt:linuxkpi::return,
fbt:linuxkpi_gpl_g1::return,
fbt:linuxkpi_drm::return,
fbt:linuxkpi_gpl_g2::return,
fbt:i915::return
/(int)arg1 < 0 && (int)arg1 >= -133 && n < 300/
{
	n++;
	printf("%Y.%09d %-14s %-44s %d tid %d\n", walltimestamp,
	    walltimestamp % 1000000000, probemod, probefunc, (int)arg1, tid);
}

fbt:linuxkpi::return,
fbt:linuxkpi_drm::return,
fbt:i915::return
/(int)arg1 < 0 && (int)arg1 >= -133 && n <= 20/
{
	stack(25);
}

END
{
	printf("\nper function (module, function, errno, count):\n");
	printa("  %-14s %-44s %4d %@d\n", @err);
}
