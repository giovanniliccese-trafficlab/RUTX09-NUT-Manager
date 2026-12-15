# Technical Notes

Deeper background on the non-obvious firmware behaviors this project had to work around. Written for anyone extending this package, building a different VUCI app for RUTOS, or debugging something that looks similar.

## Table of contents

- [The dest-root packaging mechanism](#the-dest-root-packaging-mechanism)
- [The boot-lockout saga](#the-boot-lockout-saga)
- [Shared library resolution](#shared-library-resolution)
- [USB/serial permissions](#usbserial-permissions)
- [NUT's own config-regeneration behavior](#nuts-own-config-regeneration-behavior)
- [Why `exec_privileged` calls must never block for long](#why-exec_privileged-calls-must-never-block-for-long)
- [Reverse-engineering router/SIM data sources](#reverse-engineering-routersim-data-sources)
- [Why not install via the WebUI Package Manager](#why-not-install-via-the-webui-package-manager)

## The dest-root packaging mechanism

Teltonika's Puffin SDK installs opkg package files under `/usr/local/<original-absolute-path>`, **except** for `/etc/*` and init scripts, which install at their literal real paths. So a file your package's `Makefile`/`files/` tree declares as `/usr/lib/lua/api/services/foo.lua` actually ends up on disk at `/usr/local/usr/lib/lua/api/services/foo.lua`.

This matters because:
- `/usr/local` itself is an overlayfs mount (lowerdir=squashfs, upperdir=the real writable overlay), so files there are genuinely persistent and writable.
- `/` and most of `/usr/lib`, `/usr/sbin`, `/lib` are plain **read-only squashfs** — not overlays, not symlinks. You cannot just `cp` or `ln` into them.
- Some paths (`/usr/share`) **are** real symlinks into `/usr/local/share`, so files placed in the "real" location are automatically visible there.
- Other paths genuinely need the installed files to appear at their real, non-dest-root location for the system to find them — e.g. `/usr/lib/lua/api/services` (so `uhttpd`/the VUCI dispatcher can `require()` your Lua API modules at the path it expects), `/usr/sbin` (NUT's own binaries), `/lib/nut/<driver>` (hardcoded driver paths in NUT's init scripts, independent of any UCI config).

This project's scripts handle this with two techniques, used depending on whether the target is a real symlink or a genuine read-only squashfs directory:

1. **Direct symlinks** for directories that are themselves symlinks into the dest-root tree already (no special handling needed beyond creating the symlink for the specific file).
2. **Isolated-upperdir overlay mounts** (`bridge_dir()` in `nut-manager-fix-acl.sh`) for genuine read-only squashfs directories: mount an overlayfs with `lowerdir=<target>` and a **dedicated, isolated upperdir** under `/overlay/nut-manager-bridge/<path>`, then symlink every dest-root file into the now-writable mount (`link_tree()`).

**Critical bug found the hard way**: an early version used a shared upperdir location that happened to share physical storage with the firmware's own `/usr/local` overlay. This caused silent `opkg` extraction failures and ESTALE errors, and in one case corrupted `opkg`'s own package bookkeeping, breaking `opkg remove`/`install` for *every* package, not just this one. **Always use a dedicated, isolated upperdir per bridged directory — never reuse or overlap with a system overlay's own upperdir.**

A second, related trap: a broader overlay bridge covering all of `/usr/lib` (to fix a shared-library resolution problem — see below) collided with opkg's own bookkeeping directory `/usr/lib/opkg/info/`, again breaking `opkg remove`/`install` system-wide. The fix for that specific problem turned out to be unrelated to overlay bridging entirely (see [Shared library resolution](#shared-library-resolution)).

## The boot-lockout saga

The single most dangerous bug encountered during development, and the reason this project is conservative about touching system directories.

**Symptom**: after a genuine physical reboot (not just an `opkg install`), the router would become completely unreachable — SSH refused the connection outright (not "no route to host"), the WebUI was also down, LEDs looked normal (no crash-reboot-loop), and a plain power-cycle did **not** fix it. Only a full factory-default reset recovered the router.

**Investigation**: this took roughly a month of hypothesis-driven, SSH-validated bisection across dozens of diagnostic builds, because every early hypothesis (overlay mount ordering, `init.d` `START=` priority, timing races) turned out to be a red herring — confounded by a build-configuration mistake that caused a "safe mode" flag to silently skip the actual code path being tested in several rounds of "confirmation" testing.

**Root cause, finally isolated**: bridging `/etc/hotplug.d` (even just placing a symlink inside it, even only briefly during early boot) corrupts the firewall/network into a reject-everything state, if that symlink is present during the roughly 0–80 second window while `hotplug2`/`procd` actively scan that directory at boot. Delaying the symlink's creation doesn't help long-term, because `/etc` is part of the *persistent* overlay — the symlink survives the reboot, so it's already present at the critical window on every subsequent boot, reproducing the lockup again.

**Fix**: stop touching `/etc/hotplug.d` entirely, in any form, ever. The only reason this project touched it in the first place was to expose NUT's stock USB-hotplug permission-fixing script (`30-libhid-ups`) — which was already made unnecessary by a much simpler, timing-independent fix (adding the `nut` user to the `dialout` group; see below). Once removed, the router survived many consecutive real physical reboots with no lockup and no factory reset needed.

**Takeaway for other VUCI/RUTOS packages**: treat `/etc/hotplug.d` (and likely any directory actively scanned by early-boot daemons) as off-limits for bridging techniques like the one described above, no matter how tempting a particular compatibility shim seems. If you need hotplug-style behavior, look for a narrower, purpose-built mechanism instead (in this case: fixing group membership once, rather than reacting to every device-attach event).

## Shared library resolution

Binaries living under dest-root (e.g. `upsc`/`upscmd`, which need `libupsclient.so.6`; the USB HID driver, which needs `libudev.so.1`) failed at runtime with `Error loading shared library ... No such file or directory`, because their `.so` dependencies live under `/usr/local/usr/lib/*` but nothing on the system resolves libraries from there by default.

A broader filesystem overlay bridge over all of `/usr/lib` was tried and reverted (see the dest-root section above — it collided with opkg's bookkeeping).

**Working fix**: this firmware's musl libc reads `/etc/ld-musl-armhf.path` (one directory per line) fresh on *every* process start — unlike glibc's `ldconfig`, there's no cache to refresh. Appending `/usr/local/usr/lib` to that file fixes library resolution globally, for every process on the system (including ones launched by other `init.d` scripts/`procd` that this package doesn't control, like the NUT driver itself). Since this file lives under `/etc` (not dest-root) it's part of the writable overlay and persists across normal use, but is reset by a factory reset (mirrored at `/rom/etc/ld-musl-armhf.path`) — so it must be reapplied idempotently on every boot, exactly like the other bridges.

## USB/serial permissions

USB/serial device nodes (`/dev/bus/usb/*/*`) are owned by group `dialout`, mode `0660`. NUT's own USB hotplug script would normally fix per-device permissions on attach, but (per the boot-lockout section above) that mechanism can never run safely on this firmware.

**Fix**: add the `nut` system user to the `dialout` group once (standard NUT-recommended practice for USB/serial UPS devices anyway). This works immediately, even for an already-connected device, with no dependency on hotplug timing at all.

## NUT's own config-regeneration behavior

NUT's own `/etc/init.d/nut-server` and `/etc/init.d/nut-monitor` scripts each have their own `build_config()` function that regenerates `/etc/nut/*.conf` from **separate** UCI configs (`nut_server`/`nut_monitor`) on *every* start/restart/reload — completely independent of whatever UCI config a custom package like this one defines for its own settings.

Writing `/etc/nut/*.conf` directly, as an early version of this project did, works right up until the next service restart, at which point NUT's own init script silently regenerates (and empties) those files again from its own, separate, empty UCI sections.

**Fix**: write to `/etc/config/nut_server` and `/etc/config/nut_monitor` in the exact UCI schema those init scripts expect (determined by reading the init scripts in full), and let them generate the real config files — which they do anyway on every restart, so nothing can overwrite this package's intent anymore.

A related, more subtle bug: instant-command permissions (`upscmd`) require a UCI **list** named `instcmd` (singular), not an `option` named `instcmds` (plural) — the init script's config parser (`config_list_foreach`) silently ignores the wrong name/type with no error at all, which made this one particularly hard to spot without reading the init script's source directly.

## Why `exec_privileged` calls must never block for long

VUCI's privileged-execution mechanism (`ubus` → `file`/`exec`) is synchronous and has its own internal call timeout (around 30 seconds). Early versions of the "Apply & Restart NUT" action ran a UPS-driver connection-retry loop (needed for drivers like Riello's `riello_usb`, which sometimes fail to connect on the very first attempt after a restart) **inline**, inside that same synchronous call. With more than one retry (each involving a multi-second sleep plus a service restart), the total time could exceed ubus's own timeout, causing ubus to return no result at all — the web UI would show "Apply failed: ubus call returned no result", even though the script kept running server-side and often succeeded anyway.

**Fix**: any `exec_privileged`-invoked script must return quickly. A loop with multi-second sleeps runs in a detached background subshell instead, with progress exposed via a small status file that the web UI polls every few seconds — the same pattern used for boot-time auto-provisioning status and for the USB-reset action.

## Reverse-engineering router/SIM data sources

RUTOS's own native status pages (Device info, SIM/modem status, data usage) are implemented by precompiled Lua bytecode modules (e.g. `/usr/lib/lua/api/network/sim_cards.lua`), not readable source — so instead of trying to `require()` or reverse-engineer those modules, this project calls the underlying `ubus` objects directly, confirmed live against the real router:

- `system board` / `system info` — hostname, model, kernel, uptime, load, memory.
- `gsm.modem0 info` (and its nested `.cache` table) — IMEI, modem serial, registration status, modem temperature (reported in tenths of a degree Celsius), plus `get_sim_slot`, `get_pin_state`, `get_network_info`, `get_signal_quality_value`, `get_iccid`, `get_service_provider`, `get_serving_cell`, `get_net_reg_stat_all`, `get_ue_usage_cfg` for the richer modem/cell/operator data.
- `network.interface.<name> status` + `network.device status` — per-SIM-slot interface up/down state and traffic byte counters.
- `mnfinfo get` (backed by the rpcd plugin `/usr/lib/rpcd/mnfinfo.so`, **not** `/etc/board.json`, which does not contain this data) — product code, serial number, hardware revision, batch number, bootloader version, branch, MAC addresses, and per-SIM-slot "boot-time" ICCID (available even without a SIM currently inserted). This object's correct discovery required finding the plugin via `find / -iname "*mnf*"` after an initial, incorrect guess (the `boardjson` ubus object, whose parameter format was never successfully determined) failed outright.
- `mdcollect get` (with a `period` parameter) — cumulative or period-scoped data usage totals, used for the data-limit webhook threshold (RUTOS's own native Data Limit configuration was confirmed empty/unconfigured on the test router, so this feature is entirely self-contained rather than reading any native config).

`mnfinfo`'s `sim1_pin`/`sim2_pin` fields are deliberately **never** exposed through any API endpoint or webhook field — a SIM PIN must never leave the router, consistent with this project also never transmitting NUT's own auto-generated monitoring/command passwords anywhere.

## Why not install via the WebUI Package Manager

It would be convenient to install/update this package through RUTOS's own **Package Manager → Upload package** WebUI feature instead of SSH. This was investigated thoroughly and found not to be possible for a third-party package, for a specific, confirmed reason (not just "it doesn't work"):

A real Teltonika-signed `.tar.gz` bundle (captured from an official package and inspected directly) has this structure:

```
main              <- plain-text manifest: Package, Version, Router, Firmware, tlt_name,
                     AppName, Third-Party: False, ipk_file:<name>:<sha256>, ipk_deps:<name>:<sha256>
main.sig          <- Ed25519 signature of "main", in OpenBSD signify/OpenWrt usign format:
                     "untrusted comment: signed by key <keyid>" + base64 signature
Packages          <- a standard opkg repository index (control-file metadata for every ipk)
Packages.gz       <- same, gzipped
Packages.sig      <- Ed25519 signature of Packages, same format
<name>.ipk        <- the actual package(s)
```

The upload handler (`/usr/lib/lua/api/services/packages.lua`, precompiled bytecode — recovered field/flow names via `strings`) extracts the tar.gz, globs for `.ipk` files, and critically, verifies `main.sig`'s signature against a Teltonika-held public key before accepting anything. No field combination in `main` (including `Third-Party: False`) bypasses this — the signature check is unconditional. Since no one outside Teltonika holds the corresponding private key, **no third-party package can ever pass this validation**, regardless of its contents. This is a deliberate vendor control, not a bug or a missing configuration option, and this project does not attempt to work around it.

SSH + `opkg install`/`opkg remove` remains the only supported installation path for this package.
