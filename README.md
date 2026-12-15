# RUTX09-NUT-Manager

A custom VUCI web UI package for **Teltonika RUTX09** routers (RUTOS firmware) that installs, configures and monitors **[Network UPS Tools (NUT)](https://networkupstools.org/)** directly from the router's own web interface — no SSH required for day-to-day use.

Built and battle-tested against a real **Riello** USB UPS and an **APC Back-UPS**, on a genuine factory-reset RUTX09, through dozens of iterations and some hard-won lessons about this firmware's quirks (see [docs/TECHNICAL-NOTES.md](docs/TECHNICAL-NOTES.md)).

> **Disclaimer**: this is an independent, community project. It is **not** developed, endorsed, or supported by Teltonika Networks or the Network UPS Tools project. Use at your own risk — see [LICENSE](LICENSE) for the full warranty disclaimer.

---

## What it does

- **One-click setup**: pick your UPS driver from the full NUT driver catalogue, configure it, and NUT Manager installs the required packages (`nut-server`, `nut-upsmon`, `nut-upscmd`, the driver package, `libusb-compat4`, etc.) and wires everything together automatically.
- **Survives reboots and power outages**: once configured, the UPS service re-provisions and restarts itself automatically at every boot — no manual re-click needed after a power cut.
- **Live dashboard**: battery charge, load, input/output voltage, runtime, and more — normalized across different UPS brands/drivers (which use inconsistent variable names for the same concepts).
- **Instant commands**: discovers and runs any `upscmd` command your UPS/driver supports (self-test, beeper toggle, etc.) directly from the web UI.
- **Webhooks**: fire HTTP webhooks on UPS state changes (on battery, back online, low battery, replace battery, communication lost/restored) **and** router-level events (reboot, mobile data up/down, signal below threshold, data usage limit reached) — with a per-webhook configurable field picker split into UPS / Router / SIM data groups.
- **USB recovery**: a one-click "Reset USB & Restart NUT" action that forces a software disconnect/reconnect of the UPS's USB device (equivalent to physically unplugging the cable) for UPS drivers with known intermittent-connection bugs (e.g. Riello's `riello_usb`, [networkupstools/nut#2159](https://github.com/networkupstools/nut/issues/2159)).
- **Configurable auto-retry**: some USB-to-serial UPS drivers fail to connect on the very first try after a service restart; NUT Manager retries automatically (configurable attempt count) before giving up.

## Requirements

- A Teltonika **RUTX09** router running **RUTOS** firmware (built/tested against the Puffin SDK `RUTX_R_SDK_00.07.25.1` feed — later firmware revisions should work but are not individually verified).
- A UPS supported by NUT, connected via USB (serial-attached UPS should also work through NUT's own serial drivers, but this project was developed and tested against USB-attached units).
- SSH access to the router for installation (see [Installation](#installation) — this is a hard requirement, not a shortcut: Teltonika's WebUI "Package Manager → Upload package" feature cryptographically signs/validates its bundles and cannot accept third-party packages; see [docs/TECHNICAL-NOTES.md](docs/TECHNICAL-NOTES.md#why-not-install-via-the-webui-package-manager) for how we confirmed this).

## Installation

NUT Manager ships as two opkg packages: `vuci-app-nut-manager-api` (backend) and `vuci-app-nut-manager-ui` (frontend).

1. **Build the packages** with Teltonika's Puffin SDK (see [Building from source](#building-from-source) below), or grab the pre-built `.ipk` files from a [release](../../releases) if available.
2. **Copy both `.ipk` files to the router**, e.g.:
   ```sh
   scp vuci-app-nut-manager-api_*.ipk vuci-app-nut-manager-ui_*.ipk root@192.168.1.1:/tmp/
   ```
3. **Install over SSH**:
   ```sh
   opkg install /tmp/vuci-app-nut-manager-api_*.ipk /tmp/vuci-app-nut-manager-ui_*.ipk
   ```
4. Open the router's WebUI — a new **"NUT Manager"** entry appears under **Services**.

### Updating to a newer version

Always remove the old packages before installing a new version, rather than installing over them:

```sh
opkg remove vuci-app-nut-manager-api vuci-app-nut-manager-ui
opkg install /tmp/vuci-app-nut-manager-api_*.ipk /tmp/vuci-app-nut-manager-ui_*.ipk
```

Your driver/server/monitor configuration (stored in UCI, `/etc/config/nut_manager`) and your webhooks are preserved across reinstalls.

After updating, **hard-refresh the browser page** (Ctrl+Shift+R / Cmd+Shift+R) — the WebUI's JS bundle is content-hashed per build, and a stale browser cache referencing an old chunk file can otherwise show a "page could not be loaded" error.

### Building from source

You need Teltonika's **Puffin SDK** for your firmware version (available from Teltonika's developer resources). With the SDK unpacked and its `puf` CLI available:

```sh
# copy (or symlink) both app folders into the SDK's apps/ directory, then:
puf apps build vuci-app-nut-manager-api
puf apps build vuci-app-nut-manager-ui
# or, to build everything the SDK knows about:
puf build
```

Built `.ipk` files land under the SDK's `dist/packages/` directory.

## Configuration

Inside **Services → NUT Manager** you'll find:

| Tab | Purpose |
|---|---|
| **Dashboard** | Live UPS readings (battery, load, voltages, runtime) — the default tab once everything is set up and running. |
| **Commands** | Discovers and runs instant `upscmd` commands supported by your driver. |
| **Webhooks** | Configure HTTP webhooks for UPS and router events, with a per-webhook field picker (UPS data / Router data / SIM data). |
| **Status** | Raw `upsc` output and a setup checklist (packages installed, driver installed, service running, etc.). |
| **Configuration** | Driver selection and parameters, NUT server settings (listen address/port, connection retry count), monitor settings (shutdown command, min supplies) — the default tab until setup is complete. |
| **Info** | Plugin version and build date. |

### Webhook events

**UPS events** (edge-triggered on status transitions): `ONBATT`, `ONLINE`, `LOWBATT`, `REPLBATT`, `COMMBAD`, `COMMOK`.

**Router events**: `REBOOT`, `MOBILE_UP` / `MOBILE_DOWN` (mobile data interface up/down), `SIGNAL_LOW` (per-webhook configurable signal threshold), `DATALIMIT` (per-webhook configurable data usage threshold + period). These are detected by NUT Manager's own polling dispatcher — RUTOS's native "Event Reporting" feature was investigated and found to only support SMS/Email actions, with no webhook/HTTP option, so this had to be built independently.

Each webhook can include any combination of UPS data, router system data (hostname, model, firmware, uptime, memory, serial number, MAC addresses, etc. — sourced from the router's own `mnfinfo`/`system board`/`system info` ubus objects), and SIM/modem data (operator, signal quality, serving cell info, data traffic per SIM slot, etc. — sourced from `gsm.modem0` ubus methods). SIM PIN codes are **never** exposed in any field, by design.

## USB Reset / recovery

Some USB-to-serial UPS chipsets (notably Riello's, which use a Cypress `04b4:5500` "USB to Serial" bridge chip) occasionally get wedged in a state where the NUT driver can no longer talk to them, and a plain service restart doesn't help — only physically unplugging and replugging the USB cable does. The **"Reset USB & Restart NUT"** button (Configuration tab) reproduces that exact fix in software: it finds the UPS's USB device by vendor:product ID, forces the kernel to treat it as disconnected and reconnected (via the standard Linux `sysfs` `authorized` toggle), then restarts the NUT services — all without needing physical access to the router.

## Known limitations

- Installing/updating is SSH-only — see [Requirements](#requirements) above.
- Field names for some modem/SIM data points (operator name, serving cell info) were confirmed against a Quectel EG060K-EA modem on Vodafone IT; other modem models or carriers may expose slightly different data.
- The data-limit webhook threshold is independent from (and not read from) RUTOS's own native Data Limit configuration — you set it directly in the webhook itself.

## Architecture notes / lessons learned

This router's firmware has several non-obvious behaviors around package installation (`opkg`'s dest-root mechanism), read-only filesystem areas, and boot-time service orchestration that caused real, hard-to-diagnose failures during development — including a month-long saga where a seemingly innocuous change caused the router to become unreachable after every physical reboot, recoverable only via factory reset. The root cause and the full technical writeup are in **[docs/TECHNICAL-NOTES.md](docs/TECHNICAL-NOTES.md)**, for anyone extending this project or hitting similar issues on other VUCI/RUTOS packages.

## Changelog

See [CHANGELOG.md](CHANGELOG.md) for the project's major milestones.

## Contributing

Issues and pull requests are welcome. If you're adding support for a new UPS driver's quirks, a new router event type, or new webhook data fields, please include how you confirmed the behavior (e.g. the exact `ubus call`/SSH output) — this project's reliability comes from everything being verified against a real router rather than assumed from documentation, and keeping that habit makes future changes much safer to review.

## Credits

This project was developed by **giovanniliccese-trafficlab**, in extensive hands-on collaboration with **Claude** (Anthropic's AI model), used through Claude Code.

A large share of this project's reliability comes directly from that collaboration: nearly every non-obvious fix in [docs/TECHNICAL-NOTES.md](docs/TECHNICAL-NOTES.md) — the dest-root packaging workaround, the boot-lockout root-cause investigation, the shared-library resolution fix, the ubus-timeout fix for the retry mechanism, and the reverse-engineering of the router's various data sources (`mnfinfo`, `gsm.modem0`, `mdcollect`, etc.) for the webhook fields — was reached through an iterative loop of: Claude proposing a hypothesis and the exact SSH/`ubus`/`logread` commands to test it, the author running them on the real hardware, and both parties jointly interpreting the output to decide the next step. Claude wrote the vast majority of the Lua, shell, and Vue.js code in this repository across that process, under the author's direction and with every behavioral claim verified against the real device rather than taken on faith — including several dead ends (an over-broad filesystem overlay bridge, a few incorrect field-name guesses for native ubus objects, and a thorough but ultimately conclusive investigation into Teltonika's signed-package upload mechanism, documented in the technical notes for anyone curious why it can't be bypassed) that were caught and corrected along the way precisely because of that verify-on-hardware discipline.

Thanks also to the [Network UPS Tools](https://networkupstools.org/) project, upstream of all the actual UPS driver logic this package configures and orchestrates, and to [OpenWrt](https://openwrt.org/)/[VUCI](https://github.com/openwrt/luci) for the web UI framework this builds on.

## License

Licensed under the **GNU General Public License v3.0** — see [LICENSE](LICENSE) for the full text.
