#!/usr/sbin/dtrace -Zqs
/*
 * SPDX-License-Identifier: BSD-2-Clause
 * Copyright (c) 2026 The psi915 Authors. All rights reserved.
 *
 * i915-probe.d: timeline of the i915 attach/probe path (docs/13 "Probe
 * path"): entry, return value and duration of the probe stages and of the
 * KPI calls on the docs/13 top-10 failure list.
 *
 * Live (run-time attach, e.g. devfsadm -i i915 or modload in S4a/S5a):
 *   dtrace -Zqs i915-probe.d
 * Boot-time attach (S4b/S4c/S5): as an anonymous enabling, then claim it
 * after boot, or read it from the crash dump of a hung boot
 * (collect-crash.sh runs ::dtrace_state and ::dtrace):
 *   dtrace -A -Zqs i915-probe.d     # writes /kernel/drv/dtrace.conf
 *   reboot (into the same BE)
 *   dtrace -ae                       # after boot: print and release
 *   dtrace -A                        # with no script: remove the anonymous enabling
 * Run "dtrace -A" only in the test BE (it edits that BE's dtrace.conf).
 *
 * The last "->" without a matching "<-" is where a hang sits. Return values
 * of void functions are meaningless (printed anyway). Functions inlined by
 * the compiler have no fbt probe and are silently absent (-Z).
 *
 * UNVERIFIED ON ILLUMOS.
 */
#pragma D option quiet
#pragma D option bufsize=4m
#pragma D option switchrate=10hz

int inprobe;
uint64_t t0;

fbt:i915:psi915_attach:entry
{
	inprobe = 1;
	t0 = timestamp;
	printf("%Y psi915_attach cmd %d tid %d\n", walltimestamp, arg1, tid);
}

fbt:i915:psi915_attach:return
{
	printf("%Y psi915_attach = %d after %d ms\n", walltimestamp,
	    (int)arg1, (timestamp - t0) / 1000000);
	inprobe = 0;
}

/* Probe stages, in order (i915_driver.c, display/intel_display_driver.c). */
fbt:i915:i915_pci_probe:entry,
fbt:i915:i915_driver_probe:entry,
fbt:i915:i915_driver_early_probe:entry,
fbt:i915:intel_detect_pch:entry,
fbt:i915:i915_driver_mmio_probe:entry,
fbt:i915:intel_gmch_bridge_setup:entry,
fbt:i915:intel_uncore_init_mmio:entry,
fbt:i915:i915_driver_hw_probe:entry,
fbt:i915:i915_ggtt_probe_hw:entry,
fbt:i915:i915_ggtt_init_hw:entry,
fbt:i915:intel_opregion_setup:entry,
fbt:i915:intel_dram_detect:entry,
fbt:i915:intel_display_driver_probe_noirq:entry,
fbt:i915:intel_dmc_init:entry,
fbt:i915:intel_vga_disable:entry,
fbt:i915:intel_irq_install:entry,
fbt:i915:intel_display_driver_probe_nogem:entry,
fbt:i915:intel_initial_plane_config:entry,
fbt:i915:i915_gem_init:entry,
fbt:i915:__engines_record_defaults:entry,
fbt:i915:intel_gt_wait_for_idle:entry,
fbt:i915:intel_display_driver_probe:entry,
fbt:i915:i915_driver_register:entry,
fbt:i915:psi915_drm_nodes:entry,
fbt:i915:psi915_drm_initial_fb_present:entry,
fbt:linuxkpi:lkpi_pci_attach:entry,
fbt:linuxkpi:lkpi_pci_probe:entry,
fbt:linuxkpi:lkpi_plat_pci_walk:entry,
fbt:linuxkpi:pci_enable_device:entry,
fbt:linuxkpi:pci_set_master:entry,
fbt:linuxkpi:pci_enable_msi:entry,
fbt:linuxkpi:pci_alloc_irq_vectors:entry,
fbt:linuxkpi:request_threaded_irq:entry,
fbt:linuxkpi:request_firmware:entry,
fbt:linuxkpi:request_firmware_direct:entry,
fbt:linuxkpi:firmware_request_nowarn:entry,
fbt:linuxkpi:drmglue_attach_node:entry
{
	self->t[probefunc] = timestamp;
	printf("%6d ms tid %-6d -> %s\n", t0 ? (timestamp - t0) / 1000000 : 0,
	    tid, probefunc);
}

fbt:i915:i915_pci_probe:return,
fbt:i915:i915_driver_probe:return,
fbt:i915:i915_driver_early_probe:return,
fbt:i915:intel_detect_pch:return,
fbt:i915:i915_driver_mmio_probe:return,
fbt:i915:intel_gmch_bridge_setup:return,
fbt:i915:intel_uncore_init_mmio:return,
fbt:i915:i915_driver_hw_probe:return,
fbt:i915:i915_ggtt_probe_hw:return,
fbt:i915:i915_ggtt_init_hw:return,
fbt:i915:intel_opregion_setup:return,
fbt:i915:intel_dram_detect:return,
fbt:i915:intel_display_driver_probe_noirq:return,
fbt:i915:intel_dmc_init:return,
fbt:i915:intel_vga_disable:return,
fbt:i915:intel_irq_install:return,
fbt:i915:intel_display_driver_probe_nogem:return,
fbt:i915:intel_initial_plane_config:return,
fbt:i915:i915_gem_init:return,
fbt:i915:__engines_record_defaults:return,
fbt:i915:intel_gt_wait_for_idle:return,
fbt:i915:intel_display_driver_probe:return,
fbt:i915:i915_driver_register:return,
fbt:i915:psi915_drm_nodes:return,
fbt:i915:psi915_drm_initial_fb_present:return,
fbt:linuxkpi:lkpi_pci_attach:return,
fbt:linuxkpi:lkpi_pci_probe:return,
fbt:linuxkpi:lkpi_plat_pci_walk:return,
fbt:linuxkpi:pci_enable_device:return,
fbt:linuxkpi:pci_set_master:return,
fbt:linuxkpi:pci_enable_msi:return,
fbt:linuxkpi:pci_alloc_irq_vectors:return,
fbt:linuxkpi:request_threaded_irq:return,
fbt:linuxkpi:request_firmware:return,
fbt:linuxkpi:request_firmware_direct:return,
fbt:linuxkpi:firmware_request_nowarn:return,
fbt:linuxkpi:drmglue_attach_node:return
/self->t[probefunc]/
{
	printf("%6d ms tid %-6d <- %s = %d (%d us)\n",
	    t0 ? (timestamp - t0) / 1000000 : 0, tid, probefunc, (int)arg1,
	    (timestamp - self->t[probefunc]) / 1000);
	self->t[probefunc] = 0;
}

/* Firmware names (request_firmware(fw, name, dev)). */
fbt:linuxkpi:request_firmware:entry,
fbt:linuxkpi:request_firmware_direct:entry,
fbt:linuxkpi:firmware_request_nowarn:entry
{
	printf("                    firmware \"%s\"\n", stringof((char *)arg1));
}

/* The engines wedged: no acceleration, display may still work (docs/13 #4). */
fbt:i915:intel_gt_set_wedged:entry
{
	printf("%Y intel_gt_set_wedged (GPU wedged) tid %d\n", walltimestamp,
	    tid);
	stack(30);
}

/* Linux dev_err/drm_err text reaches cmn_err; mirror warnings here too. */
fbt:linuxkpi:lkpi_vprintk_lp:entry
/inprobe/
{
	@printk = count();
}

END
{
	printa("printk calls during attach: %@d\n", @printk);
}
