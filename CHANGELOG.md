# Changelog

This project went through many small, incrementally-numbered releases during development (each one tested live against a real RUTX09 + UPS before moving on). Rather than listing every patch version, this changelog groups them into the milestones that actually mattered. Exact version numbers in parentheses reflect the internal build numbering used during development.

## Foundations (through ~1.0.33)

- Initial VUCI package structure (`vuci-app-nut-manager-api` + `vuci-app-nut-manager-ui`) for installing and configuring NUT on a RUTX09 from the WebUI.
- First end-to-end confirmation on a genuine factory-reset router with a real UPS (APC Back-UPS RS 1200SI): driver selection, config generation, service start, and live `upsc` data all working from the WebUI.
- Dashboard UI with cross-driver field normalization (different NUT drivers use different variable names for the same concepts — e.g. `battery.capacity` vs `battery.charge`).

## Packaging & permissions deep dive

- Diagnosed and worked around this firmware's `opkg` dest-root install mechanism (files land under `/usr/local/<original-path>`, with a few exceptions), which breaks naive assumptions about where installed files actually live.
- Fixed shared-library resolution for binaries living under dest-root (`upsc`/`upscmd`/the USB driver failing with "Error loading shared library") via musl's `/etc/ld-musl-armhf.path`.
- Fixed a USB permission bug (`Access denied`) by adding the `nut` system user to the `dialout` group, instead of relying on NUT's own hotplug-based permission script (which, it turned out, could never actually run on this firmware — see below).

## The boot-lockout saga (~1 month of investigation)

The most serious issue hit during development: certain filesystem bridging techniques used to make this package's files visible to the system in the right places could, under specific boot-timing conditions, corrupt the router's network/firewall state so badly that only a full factory reset would recover it — a real risk for routers deployed with no physical access.

After extensive bisection (dozens of diagnostic builds), the root cause was isolated to touching `/etc/hotplug.d` in any way during early boot. The fix: **never touch that directory**, full stop — the one feature it was used for (fixing USB device permissions on hotplug) was already made redundant by the `dialout` group membership fix above. Confirmed stable across many consecutive real physical reboots once removed.

## Boot-time automation

- Service auto-enablement at install time, via Puffin SDK's `postinst` mechanism (its `enable-init` build.conf key turned out not to apply to standalone package installs — only to full firmware images).
- Full auto-provisioning at boot: base NUT packages always installed/verified; driver package + full apply/restart automatically run if a driver was already configured — so the router recovers UPS monitoring on its own after a power outage, with zero manual steps.

## UX and reliability features

- Restyled multi-tab UI (Dashboard / Commands / Webhooks / Status / Configuration / Info), with tabs gated on setup completeness and a dynamic default tab (Dashboard when everything's healthy, Configuration otherwise).
- Instant command discovery and execution (`upscmd -l` driven).
- Cron-based webhook dispatcher (edge-triggered on UPS status transitions), independent of NUT's own `upsmon` notification mechanism (whose UCI-to-config mapping was never confirmed reliable on this firmware).
- Configurable connection-retry count for UPS drivers with known intermittent-connection issues (e.g. Riello's `riello_usb`, a documented upstream NUT bug), plus background-threaded retry execution to avoid blocking the web UI's request timeout.
- **USB Reset** action: forces a software disconnect/reconnect of the UPS's USB device (sysfs `authorized` toggle) to recover from a wedged driver state without physical access to the router.

## Router & SIM data integration

- Webhooks extended to include router system data (hostname, model, firmware/kernel version, uptime, memory, product/serial/batch/bootloader/MAC — sourced from the router's own `mnfinfo` and `system` ubus objects) and modem/SIM data (operator, signal quality, serving cell info, per-slot boot ICCID, per-SIM-slot data traffic — sourced from `gsm.modem0` ubus methods), split into separate, collapsible field-picker groups to keep the webhook configuration UI manageable.
- New router-level webhook trigger events: reboot detection, mobile data up/down, signal-below-threshold, and data-usage-limit-reached (with user-configurable thresholds, since no native RUTOS data-limit configuration is read).

## Investigated and intentionally not pursued

- **Modifying RUTOS's native Status → Overview page** to embed a NUT summary widget: no supported/documented extension point was found, and — per the lesson from the boot-lockout saga above — this project deliberately avoids touching core system files outside its own package scope. The Dashboard tab serves as the summary instead.
- **Installing/updating via the WebUI's Package Manager "Upload package" feature**: thoroughly reverse-engineered (see [docs/TECHNICAL-NOTES.md](docs/TECHNICAL-NOTES.md)) and found to require a cryptographic signature (Ed25519, `signify`/`usign` format) from a Teltonika-held private key on every uploaded package manifest — meaning no third-party package can ever pass this validation, regardless of its contents. SSH + `opkg` remains the only installation method.
