#!/usr/bin/env python3
"""Configure an isolated DietPi test VM before its first boot."""
import pathlib
import re
import secrets
import sys

path = pathlib.Path(sys.argv[1])
key = pathlib.Path(sys.argv[2]).read_text().strip()
if not key.startswith("ssh-ed25519 ") or "\n" in key:
    raise SystemExit("Invalid ephemeral SSH key")
settings = {
    "AUTO_SETUP_GLOBAL_PASSWORD": secrets.token_hex(24),
    "AUTO_SETUP_NET_HOSTNAME": "loxberry-ci",
    "AUTO_SETUP_NET_ETHERNET_ENABLED": "1",
    "AUTO_SETUP_NET_WIFI_ENABLED": "0",
    "AUTO_SETUP_NET_USESTATIC": "0",
    "AUTO_SETUP_AUTOMATED": "1",
    "AUTO_SETUP_SSH_SERVER_INDEX": "-2",
    "AUTO_SETUP_SSH_PUBKEY": key,
    "AUTO_SETUP_SWAPFILE_SIZE": "0",
    "SOFTWARE_DISABLE_SSH_PASSWORD_LOGINS": "1",
    "CONFIG_CHECK_DIETPI_UPDATES": "0",
    "CONFIG_CHECK_APT_UPDATES": "0",
    "CONFIG_NTP_MODE": "0",
    # SLIRP only guarantees ICMP to its virtual gateway, not to the Internet.
    # DietPi still checks DNS; run.sh also verifies a real HTTPS connection.
    "CONFIG_CHECK_CONNECTION_IP": "10.0.2.2",
    "CONFIG_ENABLE_IPV6": "0",
}
content = path.read_text()
for name, value in settings.items():
    pattern = rf"(?m)^#?{re.escape(name)}=.*$"
    content, count = re.subn(pattern, lambda _: f"{name}={value}", content)
    if not count:
        content += f"\n{name}={value}\n"
path.write_text(content)
