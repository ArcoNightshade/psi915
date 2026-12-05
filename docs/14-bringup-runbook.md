# First bring-up on the laptop: staged runbook

Target: Dell Latitude 5420 Rugged, i7-8650U (Kaby Lake-R, UHD 620, PCI 8086:5917), Tribblix 0m41.1 on external media.
Helper scripts: `tools/bringup/` (they print or collect; none of them modifies the system on its own).

## What is already proven, and what is not

Proven in CI, in real kernels (OmniOS r151060 and OpenIndiana 2026.10 VMs, no GPU):
- the full module set builds with the real illumos headers and gcc 14;
- `linuxkpi` loads, unloads and survives 20 load/unload cycles;
- `lkpi_ktest` runs all 15 in-kernel suites (locks, RCU, workqueues, wait queues, `kmalloc`, `xarray`, `rbtree`, ...);
- `linuxkpi_gpl_g1`, `linuxkpi_drm`, `linuxkpi_gpl_g2` and the 2.5 MB `i915` module load in order and unload cleanly
  (`i915` with no device bound: only `_init` ran).

NOT proven anywhere: anything that touches the real GPU or PCI device: attach, MMIO, interrupts, DMA/IOMMU, firmware load,
display, GuC/HuC, GEM execution. The first hardware run will most likely find problems. Every stage below is designed so a
failure costs a reboot into the known-good boot environment, not a reinstall.

Known risk found in review (docs/12, docs/13, docs/15): read `docs/13-review-pass2.md` (W1 PCI lookups from attach, G1 console
framebuffer ownership) and `docs/15-review-pass3.md` before S4b.

## Rules for every stage
1. Work in a separate boot environment (BE) created from the known-good one. Never edit the BE you rely on.
2. Keep a second machine for ssh and logs, and a serial cable (laptop serial port) for the console: `tools/bringup/console-setup.sh`.
3. Set up crash dumps first (`dumpadm`, see `console-setup.sh`), so a panic leaves something to read.
4. One change per boot. After every stage run `tools/bringup/collect-crash.sh` or `baseline-capture.sh` and keep the output.
5. GPU stays OUTSIDE IOMMU translation for the first runs: `immu-gfxdvma-enable=false` (docs/11 section 10; i915's VT-d
   workarounds depend on this being consistent).
6. Do not load `i915` on the machine you are using to read this document.

## S0: baseline (no changes)
```
sh tools/bringup/baseline-capture.sh        # versions, prtconf -pv (confirm 8086:5917), driver bindings, pools, BE list
sh tools/bringup/check-env.sh               # refuses to continue if gfx-drm's i915 is installed or prerequisites are missing
sh tools/bringup/be-plan.sh -r              # print the recovery plan; read it BEFORE going further
```
Confirm: PCI id `8086:5917`, `beadm list` shows the known-good BE, serial console and netconsole work.

## S1: build on Tribblix (not on OpenIndiana: kernels and headers differ)
```
gmake kmod DEBUG=1 && sh scripts/build-gfx.sh all DEBUG=1
sh tools/bringup/build-report.sh            # summary
sh tools/bringup/modcheck.sh                # checks undefined symbols against the running kernel before any modload
```
Send back: gcc version, `uname -v`, the first 50 error lines if the build fails. If it fails on Tribblix but CI passes on
OmniOS/OpenIndiana, the difference is a header or a toolchain detail: that is the useful feedback.

## S2: KPI only, in the test BE (no GPU involved)
```
sh tools/bringup/be-plan.sh -s s4a          # prints the BE preparation commands (does not run them)
# after rebooting into the test BE (as root):
modload /usr/kernel/misc/amd64/linuxkpi && modinfo | grep linuxkpi && modunload -i <id>
sh tools/bringup/soak.sh                    # load/unload cycles of the whole misc module set
modload build/lkpi_ktest/debug64/lkpi_ktest # 15 suites run in _init; read /var/adm/messages: "15 suites, 0 failed"
```
Spin loops: system-class kernel threads are not time-sliced; if the console freezes during `lkpi_ktest`, power off, note the last
`running suite N` line in the serial log, and send it.

## S3: DRM modules without a device (S4a in be-plan)
Load `linuxkpi_gpl_g1`, `linuxkpi_drm`, `linuxkpi_gpl_g2`, then `i915` by path, unload in reverse. This repeats what CI did,
on the real kernel and hardware.

## S4b: bind to the GPU, console-only (no mode set)
```
sh tools/bringup/be-plan.sh -s s4b          # registers pci8086,5917, sets psi915_nomodeset=1, serial console
```
- Expected: `i915` attaches, creates the text console minor, and does NOT touch the display. Serial console stays alive.
- Failure modes: hang in attach (check W1, docs/13), `modload` undefined symbol (send the text), panic (run `collect-crash.sh`).
- Watch with DTrace: `tools/bringup/dtrace/i915-probe.d`, `lkpi-calls.d`, `lkpi-irq.d`, `lkpi-dma.d`, `lkpi-errno.d`.

## S4c: same, with the framebuffer console owned by i915
Only if S4b is clean. Expected: text console on the panel through the KMS path. Known cost: after the first `card0` open
(Xorg) the framebuffer console stays off until reboot (docs/11, console handoff).

## S5a/S5b: mode setting enabled, GPU outside the IOMMU
```
sh tools/bringup/be-plan.sh -s s5a
```
Expected first success: native-resolution eDP via KMS. If the screen goes blank and the serial console is alive, the recovery
is `boot -a` with `psi915_nomodeset=1` (see `be-plan.sh -r`).

## Decision tree for failures
| Symptom | First thing to collect |
|---|---|
| hang at attach | serial log, `::threadlist -v` from a dump (`collect-crash.sh`), last `lkpi_*` DTrace output |
| black screen, system alive | `dmesg`/`/var/adm/messages`, `::msgbuf`, whether `card0` exists, ssh in |
| panic | the crash dump: `collect-crash.sh` (`::status`, `::msgbuf`, `$C`, `::findleaks`) |
| modload fails with undefined symbol | the exact symbol; `modcheck.sh` output |
| krtld relocation error | `elfdump` of the module; Tribblix gcc/ld versions |
| GPU hang / DMA fault | enable `immu-gfxdvma-enable=false`; send `kstat`/`::msgbuf` |

## What to send back after each stage
`tools/bringup/collect-crash.sh` (or `baseline-capture.sh` for S0), the serial log, and one sentence on what you saw on screen.
