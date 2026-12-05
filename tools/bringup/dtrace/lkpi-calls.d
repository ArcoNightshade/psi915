#!/usr/sbin/dtrace -Zqs
/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 The psi915 Authors. All rights reserved.
 *
 * lkpi-calls.d: count function entries in the psi915 KPI and DRM modules
 * (fbt), print the top 60 every interval and at exit.
 *
 *   dtrace -Zqs lkpi-calls.d [interval_secs] [run_secs]
 *     defaults: interval 10 s, run until ^C (run_secs 0)
 *
 * -Z: start before the modules are loaded; the enabling is expected to
 * match the fbt probes of linuxkpi* / i915 when they load (DTrace re-matches
 * retained enablings on module load). Enabling every function of i915 is
 * heavy (thousands of probes); add i915 only if needed by uncommenting.
 *
 * Interpretation: a hang shows as one KPI function (a wait, a lock, a poll
 * loop) dominating between intervals; a steady leak as allocation counts
 * (kmalloc, alloc_pages, dma_map_*) far above the free counts.
 *
 * UNVERIFIED ON ILLUMOS. Module names are those of modinfo(8).
 */
#pragma D option quiet
#pragma D option defaultargs
#pragma D option aggsize=8m
#pragma D option bufsize=8m

int secs, interval, runfor;

BEGIN
{
	interval = $1 > 0 ? $1 : 10;
	runfor = $2;
	printf("lkpi-calls: interval %d s%s\n", interval,
	    runfor > 0 ? "" : ", ^C to stop");
}

fbt:linuxkpi::entry,
fbt:linuxkpi_gpl_g1::entry,
fbt:linuxkpi_drm::entry,
fbt:linuxkpi_gpl_g2::entry
/* fbt:i915::entry */
{
	@calls[probemod, probefunc] = count();
	@permod[probemod] = count();
}

tick-1s
{
	secs++;
}

tick-1s
/secs % interval == 0/
{
	printf("\n--- %Y, %d s ---\n", walltimestamp, secs);
	printa("  %-16s %@d\n", @permod);
	trunc(@calls, 60);
	printa("  %-16s %-40s %@d\n", @calls);
	trunc(@calls);
	trunc(@permod);
}

tick-1s
/runfor > 0 && secs >= runfor/
{
	exit(0);
}

END
{
	trunc(@calls, 60);
	printa("  %-16s %-40s %@d\n", @calls);
}
