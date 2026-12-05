#!/usr/sbin/dtrace -Zqs
/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 The psi915 Authors. All rights reserved.
 *
 * lkpi-dma.d: DMA mapping traffic through the KPI (src/linux_dma.c and the
 * illumos backend in src/plat_illumos_dev.c): counts, bytes, failures and the
 * map/unmap balance per interval.
 *
 *   dtrace -Zqs lkpi-dma.d [interval_secs]      (default 10)
 *
 * What to look for:
 *   - "balance" growing without bound while the workload is steady: a
 *     mapping leak (docs/12 M3 area);
 *   - failures (dma_map_sg_attrs returning 0 entries, dma_alloc_attrs
 *     returning NULL, lkpi_plat_dma_map* returning non-zero);
 *   - map_sg with "nents in" much larger than "nents out" is normal (merged
 *     entries); nents out 0 is a failure.
 *
 * Signatures (src/linux_dma.c): dma_map_sg_attrs(dev, sgl, nents, dir,
 * attrs) returns the mapped count; dma_map_page_attrs(dev, page, offset,
 * size, dir, attrs); dma_alloc_attrs(dev, size, *dma, gfp, attrs).
 *
 * UNVERIFIED ON ILLUMOS.
 */
#pragma D option quiet
#pragma D option defaultargs

int secs, interval;

BEGIN
{
	interval = $1 > 0 ? $1 : 10;
	printf("lkpi-dma: interval %d s, ^C to stop\n", interval);
}

fbt:linuxkpi:dma_map_sg_attrs:entry
{
	self->nents = arg2;
	@n["map_sg calls"] = count();
	@sum["map_sg nents in"] = sum(arg2);
}

fbt:linuxkpi:dma_map_sg_attrs:return
{
	@sum["map_sg nents out"] = sum((int)arg1);
	@bal["sg tables mapped"] = sum((int)arg1 > 0 ? 1 : 0);
}

fbt:linuxkpi:dma_map_sg_attrs:return
/(int)arg1 <= 0/
{
	@fail["map_sg returned <= 0"] = count();
	printf("%Y map_sg FAILED nents %d ret %d\n", walltimestamp,
	    self->nents, (int)arg1);
	stack(20);
}

fbt:linuxkpi:dma_unmap_sg_attrs:entry
{
	@n["unmap_sg calls"] = count();
	@bal["sg tables mapped"] = sum(-1);
}

fbt:linuxkpi:dma_map_page_attrs:entry
{
	@n["map_page calls"] = count();
	@sum["map_page bytes"] = sum(arg3);
	@bal["pages mapped"] = sum(1);
}

fbt:linuxkpi:dma_unmap_page_attrs:entry
{
	@n["unmap_page calls"] = count();
	@bal["pages mapped"] = sum(-1);
}

fbt:linuxkpi:dma_alloc_attrs:entry
{
	self->asz = arg1;
	@n["alloc_coherent calls"] = count();
	@sum["alloc_coherent bytes"] = sum(arg1);
}

fbt:linuxkpi:dma_alloc_attrs:return
/arg1 == 0/
{
	@fail["dma_alloc_attrs NULL"] = count();
	printf("%Y dma_alloc_attrs(%d bytes) FAILED\n", walltimestamp,
	    self->asz);
	stack(20);
}

fbt:linuxkpi:dma_alloc_attrs:return
/arg1 != 0/
{
	@bal["coherent buffers"] = sum(1);
}

fbt:linuxkpi:dma_free_attrs:entry
{
	@n["free_coherent calls"] = count();
	@bal["coherent buffers"] = sum(-1);
}

/* illumos backend: one ddi_dma bind per call. */
fbt:linuxkpi:lkpi_plat_dma_map:entry,
fbt:linuxkpi:lkpi_plat_dma_map_pages:entry,
fbt:linuxkpi:lkpi_plat_dma_unmap:entry,
fbt:linuxkpi:lkpi_plat_dma_alloc_coherent:entry,
fbt:linuxkpi:lkpi_plat_dma_free_coherent:entry,
fbt:linuxkpi:lkpi_plat_dma_sync:entry
{
	@n[probefunc] = count();
}

fbt:linuxkpi:lkpi_plat_dma_map:return,
fbt:linuxkpi:lkpi_plat_dma_map_pages:return,
fbt:linuxkpi:lkpi_plat_dma_alloc_coherent:return
/(int)arg1 != 0/
{
	@fail[strjoin(probefunc, " != 0")] = count();
	printf("%Y %s returned %d\n", walltimestamp, probefunc, (int)arg1);
}

fbt:linuxkpi:dma_set_mask:entry,
fbt:linuxkpi:dma_set_coherent_mask:entry
{
	printf("%Y %s(0x%x)\n", walltimestamp, probefunc, arg1);
}

tick-1s
{
	secs++;
}

tick-1s
/secs % interval == 0/
{
	printf("\n--- %Y ---\n", walltimestamp);
	printa("  calls    %-28s %@d\n", @n);
	printa("  total    %-28s %@d\n", @sum);
	printa("  balance  %-28s %@d\n", @bal);
	printa("  FAIL     %-28s %@d\n", @fail);
	trunc(@n);
	trunc(@sum);
}
