# LoxBerry integration VM

This experimental workflow complements the existing syntax and unit-test workflow. It runs the official Debian 13 (Trixie) LoxBerry 4 installer in a disposable, full DietPi x86_64 VM rather than modifying the GitHub-hosted runner or mocking system services. No publicly reachable port, account token or SSH secret is needed. The guest uses a single-use SSH key and QEMU NAT bound to runner loopback. Guest credentials are throwaway and must never be reused or exposed.

## Run

A push to `feature/test-environment` starts the initial workflow. Once the workflow is on the default branch, GitHub's Actions UI also supports manual runs via `workflow_dispatch`: select an optional `core_ref` (branch, tag or commit in the official upstream repository). The default source is the current `master` of `LoxBerry-Project/Loxberry` (formerly `mschlenstedt/Loxberry`), not the fork containing the CI workflow. The upstream checkout is packaged as a local Git bundle and installed at that exact revision. The source repository and commit are recorded in the build log. The installer is pinned to a specific upstream commit. DietPi's published SHA-256 checksum is verified; the official image URL follows the latest Trixie image, so it is not bit-for-bit reproducible across image releases.

## VM networking

QEMU user-mode networking does not guarantee ICMP echo to external IP addresses. DietPi checks the QEMU IPv4 gateway (`10.0.2.2`) instead of pinging Quad9 (`9.9.9.9`). DNS resolution remains enabled, and the runner verifies an actual HTTPS download from the Debian repository inside the guest before installing LoxBerry. IPv6 is disabled in this isolated IPv4 test setup. A DietPi first-run error is reported immediately rather than waiting for the entire boot timeout.

## What the tests validate

- Real DietPi/Debian boot, official LoxBerry installation, reboot and exact Core commit.
- Systemd LoxBerry initialization, Apache and Mosquitto service health.
- HTTP frontend response and execution of the administration CGI.
- Installed Perl/Python SDK imports, PHP runtime and PHP SDK syntax.
- Authenticated MQTT publish/subscribe round trip when a broker user is configured.

The job fails on a failed assertion. On completion or failure, Actions stores build, installer, DietPi, test and service logs as an artifact for seven days. No VM disk or private key is uploaded. Hardware-specific and Sonos/Miniserver-connected tests are not included. New integration checks can be added to `guest-smoke.sh`; plugin-install tests can be added later with a controlled source and a mock device or test environment.

GitHub-hosted runners do not guarantee nested virtualization. The script attempts KVM when available and falls back to QEMU software emulation; the initial run can be slow. The workflow timeout is 110 minutes. A first successful end-to-end run is required before treating it as a stable baseline.
