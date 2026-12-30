### Summary
Fixes two related bugs uncovered when a PE0/PE1 Data Bus Error aborts `wfo_attach()` during recovery (observed on Youhua PT1570-H10-CT-2P5G running Linux 7.4, [OpenONU/OpenONU#48](https://github.com/OpenONU/OpenONU/issues/48)):

1. **Fix permanent `wfo radio0 NI attach failed: -16` (`-EBUSY`) leak across PE recovery rollback**:
   - When `wfo_attach()` fails after `wfo_ni_prepare()` has already attached the NI radio slot (`ni->wifi_radio[slot].active = true`), `wfo_cleanup()` observes `rx_stop_err = -EIO` (`-5`) and properly defers `rtl9617c_ni_wifi_radio_detach()` while the PE core may still be live — **but still clears `pe->ni_active = false`**.
   - Immediately afterwards, `rtl9617c_wfo_recover_backend()` calls `ops->halt_all_cores()` (placing both PE0 and PE1 into hardware reset) and then calls `ops->halt_and_reclaim()` -> `wfo_ni_release()`. Because `pe->ni_active` was already cleared, `wfo_ni_release()` returns early without ever calling `rtl9617c_ni_wifi_radio_detach()`, permanently wedging `ni->wifi_radio[slot].active = true` until reboot and causing `-EBUSY` (`-16`) on every subsequent recovery attempt.
   - Track deferred NI teardown with `pe->ni_retained` so `wfo_ni_release()` (invoked by `wfo_halt_and_reclaim()` once both PE cores are halted, and by the unattached `wfo_free_radio()` path once both PE slots are quiesced) cleanly detaches the retained NI slot and reclaims in-flight EQ chains.

2. **Defense-in-depth ATU shadow guard in `wfo_dma_in_kseg1()`**:
   - `pe-core.c` already rejects the 6 Taroko CP3 ATU shadow windows (`0x0fc00000`, `0x10000000..0x13000000`, `0x1fc00000`) via `pe_probe_dma_overlaps_atu()`, whereas `wfo_dma_in_kseg1()` only checked `end <= 0x20000000`.
   - On kernels with upstream Linux commit `7b9f263909a5` (`of: reserved_mem: only support one <base size> entry in reg property`), entries 1..5 of a multi-reg `pe-atu-shadow@fc00000` DTS node are ignored, allowing WFO coherent rings and RX `sk_buff` allocations to land inside ATU MMIO apertures and trigger immediate AXI Data Bus Errors (`Cause=0800001c`, `BadVAddr=b0xxxxxx/b3xxxxxx`).
   - Expose `pe_probe_dma_overlaps_atu()` internally via `pe_probe.h` (no duplicated window table) and check `!pe_probe_dma_overlaps_atu(dma, end)` inside `wfo_dma_in_kseg1()`.

### Companion DTS PRs
- `crysister/rtl9617c-immortalwrt` / `lyq1996/rtl9617c-openwrt`: split `pe-atu-shadow@fc00000` into 6 single-`reg` `no-map` `/reserved-memory` child nodes.
