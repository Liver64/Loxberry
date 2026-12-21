See what's new: https://wiki.loxberry.de/installation_von_loxberry/die_versionen_des_loxberry/whats_new_in_v400

> ⚠️ **NEVER EVER install this upgrade if you do not have a WORKING BACKUP of your installation!**
> This is a major release with significant changes. Please read the release notes carefully before upgrading.

---

## 🆕 What's New in 4.0.0.15 (Bugfix Release)

This bugfix release addresses a number of issues reported after 4.0.0.14.

### Security

- **`logfile.cgi` path traversal fixed** (#1549): the log viewer meant to restrict reads to the log directories but only stripped a prefix, so a `../` in the parameter escaped it. Paths are now canonicalized (resolving `..` and symlinks) and must stay inside the allowed bases.

### MQTT Gateway V2

- **More self-telemetry** (#1547): the gateway now publishes messages received/sent, failures, average and maximum processing time, queue depth, subscription/VI/Miniserver counts, CPU, memory, uptime and version — retained, under `<host>/mqttgateway/`.

### Remote Connect

- **cloudflared installed on upgrades** (#1545): upgraded systems were missing the Cloudflare Tunnel daemon (only fresh installs got it). The 4.0.0.15 update script now adds the apt repository and installs the package.

### Plugin System

- **`SYSTEM.ARCHITECTURE` now works** (#1540): the installer's architecture restriction never matched a real architecture string; it is enforced correctly now, with a clear message naming the required and the detected architecture.
- **Healthcheck `logfile` / `url` passed through** (#1546): both documented optional fields from a plugin healthcheck now reach the display (Logfile button, Wiki link).

### Backup

- **Reliable Raspberry Pi detection** for the SD-card backup: no more false "not a Raspberry" warning on real Pis (upgraded systems and 64-bit Pi 4/5 included). The check is now multi-stage; `bin/showpitype` is fixed for aarch64 and extended to Pi 4/5; and `is_raspberry.cfg` is created reliably by the installer and retro-created on upgrade.
- **"Every n weeks" schedule fires again** (#1543): the old crontab prefix could never work (unescaped `%`, bash-only syntax under dash, single-weekday rule). The week decision moved into `clone_sd_cron.pl`, counting whole weeks — every selected weekday of a due week now runs.

### Logging

- **Plugin install logs kept permanently** (#1539): log maintenance no longer gzips, truncates, deletes or count-trims `log/system/plugininstall/`.
- **Mosquitto logfile mode 660** rolled out via the 4.0.0.15 update script, plus a `log_maint` fix so a broker logfile it cannot truncate no longer grows unbounded.

### UI (LoxBerry Design System / jQuery Mobile)

- **jQM search field usable again in plugins** (#1548)
- **Native radio/checkbox of jQM controlgroups hidden** (#1541)
- **Install status banner no longer covers popups** (#1544)

### Libraries

- Python ports of the LoxBerry libraries added (System, Log, JSON, Web, IO, Storage); `python3-paho` bundled.

---


## 🚀 What's New in V4.0.0

### AppStore

LoxBerry V4.0 ships a built-in **AppStore** — a searchable plugin catalogue directly integrated into the LoxBerry UI.

- Browse all available plugins from within LoxBerry — no need to visit the Wiki Plugin Archive manually
- **Filter by name, author, status or LoxBerry version** compatibility
- **One-click install**: select a plugin from the catalogue and go straight to the Plugin Installation page with the URL pre-filled
- **Version compatibility check**: plugins that require a newer LoxBerry version show an inline notice and a disabled install button
- Catalogue is fetched from the LoxBerry wiki and **cached locally** (configurable TTL, default 60 min) — works offline with a stale cache
- AppStore URL and cache TTL are configured in `general.json` (section `Appstore`)
- Accessible via the **AppStore tab** in the bottom navigation bar and via the **AppStore öffnen** button on the start page

### MQTT Gateway V2 (Python-based, asyncio)

LoxBerry V4.0 ships a completely rewritten MQTT Gateway. The new **Gateway V2** is based on Python asyncio and replaces the single-threaded Perl-based Gateway V1.

- **Fully asynchronous** message processing — no more blocking on slow Miniserver connections
- **Per-virtual-input locking** prevents concurrent HTTP/UDP sends for the same VI
- **Retained MQTT messages** are handled correctly: the broker's retained messages on subscribe are cached locally but not forwarded to the Miniserver (avoiding false triggers on reconnect)
- **Independent log level** setting for Gateway V2 (separate from system log level)
- **Gateway V1 and V2 coexist** — switchable via the MQTT settings page without reinstallation
- **Graceful shutdown and reliable restart** — SIGKILL ensures the Python process is fully stopped before restart; V1 gateway is killed automatically on V2 start (migration safety)
- **Python venv auto-repair** at boot: the boot daemon verifies the venv is present and packages are importable; if broken or missing, the venv is automatically recreated from 
- Gateway stop state **persists across reboots** via the  flag — a manually stopped gateway stays stopped after reboot
- Gateway **refuses to start** when no Miniserver with an IP address is configured, with an inline notification on the settings page
- **MQTT status topics** published by the gateway, compatible with V1 layout

### MQTT TLS Encryption (Experimental)

- Full **TLS encryption support** for the local Mosquitto broker and external MQTT brokers
- **CA certificate upload** for validation of external broker certificates
- TLS connection status shown in the connection info box on the settings page
- Mosquitto configuration automatically updated on TLS save; certificates auto-generated on first use
- TLS section is marked **Experimental** in the UI

### Notifications

- **MQTT notification publisher**: after every  call, notification statistics are published to MQTT (compatible with home automation dashboards)

### UI Improvements

- Modern Template System with Theme support
- Completey rewritten WebUI
- Introduction of the LoxBerry Design System - as a replacement for outdated JQuery Mobile

### Plugin System

-  support added to the plugin installation system with a dedicated documentation button
- Miniserver **geocoordinates** (latitude/longitude) are fetched automatically from 
- SVG Icons are allowed (and recommended) now

### Mail Configuration

- **Separate sender and recipient** email addresses in the mailserver/notification configuration
- SMTP passwords containing  are now preserved correctly when reading msmtprc config

### New File Manager

- The filemanager is based on the great elFinder project now

---

## Known Issues

- None at this time. Please report issues at https://github.com/mschlenstedt/Loxberry/issues

---

## Migration Notes

- **Gateway V1 → V2**: Switch via *MQTT Settings → Gateway Version*. After switching, restart the gateway. V1 is automatically stopped when V2 starts.
