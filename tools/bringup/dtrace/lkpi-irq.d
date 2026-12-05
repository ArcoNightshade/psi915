#!/usr/sbin/dtrace -Zqs
/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 The psi915 Authors. All rights reserved.
 *
 * lkpi-irq.d: interrupt delivery through the KPI. Shows interrupt
 * allocation (MSI or INTx), the illumos handler (lkpi_intr_handler in
 * src/plat_illumos_dev.c), claimed/unclaimed counts, handler latency,
 * threaded-IRQ and tasklet work items, and i915's gen8 handler.
 *
 *   dtrace -Zqs lkpi-irq.d [interval_secs]      (default 5)
 *
 * Start it before the modload / boot attach (or as an anonymous enabling,
 * docs/14 S4) to see the allocation calls. Cross-check with intrstat(8)
 * and "echo ::interrupts -d | mdb -k".
 *
 * What to look for (docs/13 P2, item 3 and 10 of the probe list):
 *   - pci_alloc_irq_vectors / pci_enable_msi returning < 0, then
 *     request_threaded_irq with irq 0 or a negative return: no interrupt;
 *   - handler calls 0 after the GPU was used (GMBUS/AUX time out, engines
 *     wedge): interrupts not delivered;
 *   - unclaimed >> claimed: shared or spurious interrupts (INTx).
 *
 * DDI_INTR_CLAIMED is 1. UNVERIFIED ON ILLUMOS.
 */
#pragma D option quiet
#pragma D option defaultargs

int secs, interval;

BEGIN
{
	interval = $1 > 0 ? $1 : 5;
	printf("lkpi-irq: interval %d s, ^C to stop\n", interval);
}

fbt:linuxkpi:pci_alloc_irq_vectors:entry
{
	self->amin = arg1;
	self->amax = arg2;
	self->aflags = arg3;
}

fbt:linuxkpi:pci_alloc_irq_vectors:return
{
	printf("%Y pci_alloc_irq_vectors(min %d max %d flags 0x%x) = %d\n",
	    walltimestamp, self->amin, self->amax, self->aflags, (int)arg1);
}

fbt:linuxkpi:pci_enable_msi:return,
fbt:linuxkpi:lkpi_pci_intx_default:return
{
	printf("%Y %s = %d\n", walltimestamp, probefunc, (int)arg1);
}

fbt:linuxkpi:lkpi_plat_intr_alloc:entry
{
	printf("%Y lkpi_plat_intr_alloc(types 0x%x min %d max %d)\n",
	    walltimestamp, arg1, arg2, arg3);
}

fbt:linuxkpi:lkpi_plat_intr_alloc:return
{
	printf("%Y lkpi_plat_intr_alloc = %d\n", walltimestamp, (int)arg1);
}

fbt:linuxkpi:request_threaded_irq:entry
{
	self->irq = arg0;
}

fbt:linuxkpi:request_threaded_irq:return
{
	printf("%Y request_threaded_irq(irq %d) = %d\n", walltimestamp,
	    self->irq, (int)arg1);
}

fbt:linuxkpi:free_irq:entry
{
	printf("%Y free_irq(irq %d)\n", walltimestamp, arg0);
}

fbt:linuxkpi:lkpi_intr_handler:entry
{
	self->ts = timestamp;
}

fbt:linuxkpi:lkpi_intr_handler:return
/self->ts/
{
	@c[arg1 == 1 ? "claimed" : "unclaimed"] = count();
	@lat["handler ns"] = quantize(timestamp - self->ts);
	@cpu["handler on cpu"] = lquantize(cpu, 0, 64, 1);
	self->ts = 0;
}

fbt:linuxkpi:lkpi_irq_dispatch:entry
{
	@c["lkpi_irq_dispatch"] = count();
}

fbt:linuxkpi:lkpi_irq_thread_work:entry
{
	@c["threaded irq work"] = count();
}

fbt:linuxkpi:lkpi_tasklet_work:entry
{
	@c["tasklet work"] = count();
}

fbt:i915:gen8_irq_handler:entry
{
	@c["i915 gen8_irq_handler"] = count();
}

fbt:i915:gmbus_wait:return
/(int)arg1 != 0/
{
	@c["i915 gmbus_wait error/timeout"] = count();
}

tick-1s
{
	secs++;
}

tick-1s
/secs % interval == 0/
{
	printf("\n--- %Y ---\n", walltimestamp);
	printa("  %-32s %@d\n", @c);
	trunc(@c);
}

END
{
	printa(@lat);
	printa(@cpu);
}
