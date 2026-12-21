> ⚠️ **NEVER EVER install this upgrade if you do not have a WORKING BACKUP of your installation!**

---

## 🆕 What's New in 4.0.1.7 (Bugfix Release)

> **This is a pre-release.** It is offered only to LoxBerrys set to "Pre-Release" in the update settings.

This bugfix release repairs the PHP version on LoxBerrys where an update switched the command line to PHP 8.4, and keeps broken package sources of plugins from failing the LoxBerry update. It also contains all changes of 4.0.1.6 and the releases before, listed further below.

### PHP

- **Command line PHP switched to 8.4**: the PHP metapackages (`php`, `php-cli`, `libapache2-mod-php`, ...) depend on the newest PHP at packages.sury.org. The Bullseye installer sets PHP up with these metapackages. Upgrading them (update script of 4.0.1.2, nightly Debian/PHP updates since 4.0.1.3) installed PHP 8.4, and the command line PHP switched to it - plugins running PHP scripts (e.g. Miniserver Backup) failed. Apache was not affected.
- **Repair**: the update sets the command line PHP back to the version Apache runs (7.4 if Apache runs none), fixes it like the installer does (`update-alternatives --set`), installs missing packages of that version, keeps them from being removed by autoremove and sets up the LoxBerry ini files.
- **Debian/PHP updates keep the active PHP version**: every run notes the PHP version of the command line and of Apache before the upgrade and sets it back afterwards if an upgrade changed it. Apache is checked afterwards; if it does not come up, the previous state is restored.
- The update script of 4.0.1.2 upgrades only the packages of the installed PHP versions, no longer the metapackages.

### Updates

- **Broken package sources of plugins no longer fail the update**: a source with a missing or expired key or without a Release file (e.g. one added by a plugin for an older Debian release) made `apt-get update` end with an error, and every update script calling it was marked as failed - again after every reset. apt ignores such a source and updates all others anyway. LoxBerry Update now counts an error only if a source LoxBerry needs is broken (Debian, Raspberry Pi, packages.sury.org); a broken source of anybody else is logged as a warning with its file and the reason (#1617).
- Network problems are no longer reported as "All servers give an error" - apt reports them as warnings and they never failed the update; a real error now names the broken source.

---

## What's New in 4.0.1.6

This bugfix release fixes an error entry of the nightly LoxBerry update check. It also contains all changes of 4.0.1.5 and the releases before, listed further below.

### Updates

- **Update check no longer collides with the Debian/PHP updates**: LoxBerry starts all nightly jobs at the same minute (04:23 daily, 04:33 weekly, 04:43 monthly). With the update check set to daily, it started in the same second as the Debian/PHP updates (since 4.0.1.3), found them running and stopped with "another update is running" - an error entry every night the Debian/PHP updates were due, and no automatic LoxBerry update on those nights.
- **Staggered start**: the LoxBerry update check starts with a random delay of up to 15 minutes (daily, weekly and monthly) - this also spreads the requests of all LoxBerrys to GitHub. The Debian/PHP updates start between 04:53 and 05:23.
- **Waiting instead of failing**: started at night, the update check, the LoxBerry update and automatic plugin updates wait up to 2 hours for a running update or installation. Started from the WebUI they still report at once.
- The interval of the Debian/PHP updates counts from the start of a run, so the varying start time never skips a day.

---

## What's New in 4.0.1.5

This bugfix release replaces 4.0.1.4, which was withdrawn: on LoxBerrys with their own web or SSL port, the update made the WebUI unreachable (403 for every page). It contains all changes of 4.0.1.4 and of the pre-releases 4.0.1.0 and 4.0.1.1, listed further below.

### Apache

- **No more 403 after the update on LoxBerrys with their own web or SSL port**: since 4.0.1.0 the update copied the Apache templates for the LoxBerry VirtualHosts (`<VirtualHost *:80>` / `*:443`) over the installed files. Apache kept listening on the port set in the WebUI, but no VirtualHost matched it any more, so every request was answered with 403 - including the error page itself.
- **The update keeps the ports Apache listens on**: the VirtualHosts now get exactly the HTTP and HTTPS ports from `ports.conf`. The files are edited in place instead of replaced, so own certificates and other changes in the SSL VirtualHost stay.
- **Leftovers of an unconfirmed port change are cleaned up**: a port change that was never confirmed in the WebUI left a second VirtualHost (`000-default_<port>.conf` / `001-default-ssl_<port>.conf`) behind. Both ports keep working, the leftover moves to the backup.
- **Apache is never left in a worse state**: before the change Apache is checked on every port, the previous config is saved to `system/apache2/backup/`. After configtest and reload the check is repeated - if Apache is down or a port that answered before does not answer any more, the previous config is restored.
- LoxBerrys broken by 4.0.1.0 - 4.0.1.4 are repaired by this update.

### Web server settings (System → Services)

- **Web port, HTTPS and HTTPS port in one step**: all three settings are saved together. Before, saving "HTTPS on" together with a new HTTPS port ran both actions despite the "only one change at a time" hint, and the port change could stop half way - a second VirtualHost, two Listen lines and a stopped SSDP service were left behind.
- **HTTPS can be switched off from an HTTPS page**: opened via HTTPS, the checkbox was disabled - a disabled field is not sent by the browser, so every save switched HTTPS off and the page broke off.
- **Old and new address work at the same time until the change is completed**: on "Save" Apache serves the old and the new ports (also for HTTPS), then the browser is sent to the new address. There the change is completed and the old ports are removed. If the new address cannot be reached, LoxBerry stays reachable on the old one, and the page offers to complete or discard the change.
- **Never a broken web server**: the Apache config is saved and tested before every change; Apache reloads in the background and is checked on every port afterwards - if it answers worse than before, the previous config is restored. Log: `log/system/webserverconfig.log`.

---

## What's New in 4.0.1.4

This bugfix release makes automatic Debian and PHP updates work - with a routine of LoxBerry itself instead of unattended-upgrades - and closes PHP2Shell (CVE-2026-109618 / CVE-2026-109619). It also contains all changes of the pre-releases 4.0.1.0 and 4.0.1.1, listed further below.

### Security

- **Automatic updates never ran**: DietPi masks the apt-daily timers, so unattended-upgrades was never started. In addition its allowed origins did not match the Debian security archive, and PHP from packages.sury.org was not allowed at all.
- **New: Debian and PHP updates by LoxBerry**: `sbin/osupdate.pl` runs every night from LoxBerry's cron.daily and installs the updates in the interval chosen in the WebUI. unattended-upgrades checks the packages one by one - on a LoxBerry with a backlog of 160 security updates it calculated for more than two hours and blocked dpkg all the time. LoxBerry lets apt select the same packages in seconds. unattended-upgrades is removed.
- **PHP2Shell (CVE-2026-109618 / CVE-2026-109619)**: the installed PHP packages (7.4 and 8.x) are upgraded right after the update. `session.upload_progress` is disabled for Apache as an additional mitigation.
- **Expired or missing PHP repository**: LoxBerrys installed with the bookworm installer use a key of packages.sury.org that expired on 2026-02-04, some had lost the repository completely. The keyring is refreshed and exactly one repository entry is written.
- **Debug symbol packages blocked PHP upgrades**: `*-dbgsym` packages depend on the exact version of their package. They are removed.

### UI (LoxBerry Design System)

- **Choice of updates**: "Security updates only" (Debian security archive, plus packages.sury.org and the Raspberry Pi repository, which have no security archive of their own) or "All updates" (additionally the Debian point releases and all other package sources, like dietpi-update). With "Security updates only" APT pins of plugins (`/etc/apt/preferences.d`) are not used, so a plugin pin cannot pull in updates from third-party repositories; packages on hold are never touched.
- **Automatic reboot**: if an update requires a reboot (kernel, libc, systemd, OpenSSL), LoxBerry reboots right after the nightly run - only when enabled and only when needed. Otherwise the WebUI shows that a reboot is required.
- **Status**: last run, number of updated packages, errors and a pending reboot. The log files are in the LoxBerry Update History.
- The previous settings (interval, automatic reboot) are kept.

---

## What's New in 4.0.1.1

### MQTT Gateway V2

- **Gateway V2 no longer stays down when its Python environment is incomplete**: before each start, `mqtt-handler.pl` only checked whether the gateway's Python venv contained `bin/python3`. A venv without the packages `aiomqtt` and `aiohttp` counted as ready. This happens when pip failed while the venv was created (no internet, DNS not ready during boot), or when a distro upgrade changed the Python minor version, so the packages sit in a directory the new Python ignores. The gateway then died at its first import, before it could write anything to its log, and the watchdog restarted it every five minutes without success. The handler now test-imports the packages before each start and rebuilds the venv if that fails. pip errors are written to the `mqtt-handler` log, and a notification appears if the gateway still cannot start; the next start (watchdog, WebUI or reboot) tries again.

---

## What's New in 4.0.1.0

This bugfix release addresses a number of issues reported after 4.0.0.15 and adds a watchdog for MQTT Gateway V2.

### Security

- **SMTP password no longer written to the Apache log** (#1590): when reading `msmtprc`, the mailserver page printed every key with its value to STDERR - including the password, which ended up in the Apache error log on every save or test mail. The debug output is removed.

### MQTT Gateway V2

- **Watchdog for Gateway V2** (#1567): a crashed or hanging gateway stayed down until restarted by hand - the Healthcheck only reports it. A new watchdog checks every minute and restarts the gateway if its process is gone, or if it still runs but its keepalive in the broker is older than 3 minutes (it hangs or lost the broker). A gateway stopped on purpose stays stopped. Every restart is logged (`mqttgatewaywatchdog.log`) and shown as a notification; after 3 restarts within an hour the watchdog gives up for that hour and reports an error.
- **"Standard" subscriptions go to the standard Miniserver again** (#1576): the WebUI stores "Standard (Miniserver)" as an empty Miniserver list and the standard Miniserver as `Main.msno`. Gateway V2 never read `Main.msno` and sent all of these to Miniserver 1. Gateway V1 did use it, so this was a regression when switching to V2.
- **"Scan Miniserver" in the Subscriptions tab** (#1568, #1570): reads the virtual inputs (including "Virtual HTTP Input Command") from the Miniserver's program file and suggests matching topics to subscribe. This replaces the former V1 → V2 migration.
- **Switching the gateway version restarts the gateway** (#1573): the new version was saved, but the old gateway kept running, so the Traffic tab showed no data after switching from V1 to V2.
- **VI names in the WebUI built like in the gateway** (#1569): the error filter in the Subscriptions tab only replaced `/`, while the gateway also replaces blanks and `%` - topics with blanks showed an error in Traffic but not in Subscriptions.
- **Subscription groups stay collapsed with an active filter** (#1592): every discovery refresh (30 s) re-opened all matching groups, and the stored open/closed state was not applied after a reload.

### MQTT Gateway V1

- **No more silence after a reconnect** (#1571): after an automatic reconnect to the broker, `Net::MQTT::Simple` cleared the wrong list and never subscribed again. The gateway kept running and publishing, but received nothing until restarted - in reported cases for a day and more. Backport of the upstream fix (1.33).

### MQTT Finder

- **Topics with special characters and valid UTF-8** (#1576, #1593): the Finder stored topics as UTF-8 bytes but payloads as decoded characters. Depending on the other payloads, `/dev/shm/mqttfinder.json` became invalid UTF-8 (any payload with e.g. `°C` - strict readers like PHP `json_decode` or plugins failed on the whole file) or every topic with special characters was double-encoded (`12–CYA` became `12â€“CYA`, and a subscription to it never got data). Payloads are stored as UTF-8 bytes now.
- **`mqttfinder.json` always present** (#1593): the file was deleted and recreated every second, so readers could find no file or an empty one. It is now written to a temporary file and renamed.
- **No second Finder at boot** (#1578): the Finder watchdog (cron, every minute) could start a Finder before the boot daemon started another one, and both kept running. The daemon now checks first.
- **Finder watchdog keeps its log**: only the last restart remained, because the log was recreated on every restart.

### System Time

- **The time server is handed to DietPi** (#1581): on DietPi the System Time window applied its server once on save and never again - the hourly sync and the boot sync were disabled for DietPi, while systemd-timesyncd synced with DietPi's own settings. LoxBerry now sets server, sync interval and timezone with DietPi's own functions (the same ones `dietpi-config` uses). The "use timeserver" checkbox is replaced by DietPi's sync modes (at boot / daily / hourly / continuously). Several servers, `gateway` and `default` are accepted; a new server is checked first and nothing is changed if it does not answer.

### Plugin System

- **Optional `[MAINTAINER]` section in `plugin.cfg`** (#1586): a developer who takes over a plugin keeps `[AUTHOR]` unchanged (it identifies the plugin, changing it breaks upgrades) and adds the own name in `[MAINTAINER]` (`NAME`, `EMAIL`). Plugin management then shows "maintained by", installation hints go to the maintainer, and `get_plugins()` returns `PLUGINDB_MAINTAINER_NAME` / `PLUGINDB_MAINTAINER_EMAIL` (Perl, PHP, Python). Older LoxBerry versions ignore the section.
- **A failed new installation leaves no traces** (#1589): a `preroot` or `preinstall` script exiting with 2 left the plugin in the plugin database without files, so the next attempt ran as an upgrade; the unpacked archive also stayed in `data/system/tmp/uploads`. Both are cleaned up now.
- **`SYSTEM.ARCHITECTURE` with blanks**: a list written as `aarch64, x86_64` aborted the installation on supported systems, because the blank was part of the compared name.
- **No more `chown` warnings in the installation log** (#1591): `owner.group` replaced by `owner:group`.

### Remote Connect

- **Only LoxBerry's own tunnel is touched** (#1558): Remote Support found its `cloudflared` by process name, so start/stop/status also hit any other `cloudflared` on the system. It is now tracked by PID.
- **Tunnel URL read by pattern** (#1560): the URL was taken from a fixed column of the `cloudflared` log and would break silently if the log layout changed.

### Web Terminal

- **Native systemd unit** (#1566): the Debian package only ships a SysV script, so systemd logged a deprecation warning and started an unused second terminal on port 4200, which LoxBerry stopped again right away. LoxBerry now ships its own `shellinabox.service`; the terminal runs under systemd and is restarted if it crashes. `known_hosts` no longer grows by one entry on every start.

### Healthcheck

- **No disk space warning with plenty of space** (#1572): the RootFS check warned below 10 % free, even with tens of gigabytes left on large disks. More than 4 GB free counts as OK now.

### Network & Boot

- **`sethosts.sh` works before the default route is up** (#1553): the interface was parsed from `route`, which can be empty during early boot.
- **Date/time test in `loxberryinit.sh` repaired** (#1552): a malformed `[ … ]` made the condition always false.
- **Mosquitto log directory created with full privileges** (#1550): with a unit that sets `User=mosquitto`, the systemd drop-in could not create the log.

### UI (LoxBerry Design System / jQuery Mobile)

- **No more intermittent "access denied" (AH01797)** (#1555): `.htaccess` mixed old and new Apache access control, which denied requests at random - most often the Log Manager's live refresh, whose log then grew while it was open.
- **Update status as a small pill** (#1577): the full-width bar "An update or installation is running" covered the tab bar; it is now a compact pill in the bottom right corner.
- **Package installs detected without warnings** (#1584): the footer's check for `unattended-upgrade` wrote a `pgrep` warning to the Apache log on every poll and never matched. It now also detects `apt`.
- **Legacy templates in Czech** (#1580): the Czech header/footer for old plugins was generated in the system language.
- **Tab bar follows the active theme again** (#1563).
- **AppStore**: umlauts in language strings no longer appear garbled (#1559), and sub-pages of plugin wiki pages are no longer listed as plugins (#1562).

### Libraries

- **`LoxBerry::Auth` - token authentication at the Miniserver** (Perl, PHP, Python): plugins no longer have to send the plaintext password on every request. Supports GET and POST requests with a body.
- **`LoxBerry::JSON` write() no longer loses data** (#1536): the file was truncated before the lock was held, so a write that could not get the lock left a 0-byte file; a failed open could loop forever at 100 % CPU. The lock timeout is now 30 s. Same fix in the Python port.
- **PHP**: `phpMQTT` works with PHP 8 (#1585), `readlanguage()` no longer raises an "undefined variable" notice (#1583), and `LBLog` honours `"stderr" => 0` / `"stdout" => 0` instead of only checking that the key exists (#1582).

---

## Known Issues

- **Mosquitto 2.1 from the Mosquitto repository** (e.g. installed via `dietpi-software`) cannot write its log, because it no longer follows the log symlink LoxBerry uses (#1550). The Debian package (2.0.x) is not affected - please use it.
- Please report issues at https://github.com/mschlenstedt/Loxberry/issues

---

## Migration Notes

- **PHP repair**: if Apache has to load PHP again, it is restarted once after the update has finished (`journalctl -u 'loxberry-phpfix-*'`); the result is written to the update log.
- A broken package source of a plugin is listed as a warning in the update log - repair or remove it, e.g. by updating or reinstalling the plugin that added it.
- **Nightly jobs**: the LoxBerry update check starts between 0 and 15 minutes after its cron time, the Debian/PHP updates between 04:53 and 05:23.
- A LoxBerry that already shows 403 after 4.0.1.0 - 4.0.1.4 can be updated from the command line (as root): `$LBHOMEDIR/sbin/loxberryupdatecheck.pl querytype=prerelease update=1`
- The Apache config before the update is saved in `$LBHOMEDIR/system/apache2/backup/`.
- The update changes the system on DietPi based LoxBerrys only. Old Raspbian based installations are left unchanged, automatic updates are not available there.
- The first run happens in the night after the update (between 04:53 and 05:23). On a LoxBerry that has not been updated for a long time, installing the pending packages can take a while.
- The PHP packages are upgraded in the background right after the update (`journalctl -u 'loxberry-securityupdate-*'`). Apache restarts once during this.
- Manual run as root: `$LBHOMEDIR/sbin/osupdate.pl` (add `dryrun=1` to only show what would be installed).
- In our tests a Raspberry Pi 4 installed a backlog of 247 security updates in less than 7 minutes and rebooted afterwards.
- **System Time**: the NTP server you set in LoxBerry is handed to DietPi once during the update. From now on DietPi keeps the time in sync; set server, sync interval and timezone in *System Time* as before.
- **Web Terminal**: now runs as systemd unit `shellinabox.service`; the daemon script `06-shellinabox` is removed by the update.
- **Gateway V1 → V2**: Switch via *MQTT Settings → Gateway Version*. The gateway restarts automatically when the version is switched; use *Scan Miniserver* in the Subscriptions tab to subscribe to the topics your Miniserver uses.


