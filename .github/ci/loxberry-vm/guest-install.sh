#!/usr/bin/env bash
# This script is executed only inside the disposable DietPi VM.
set -euo pipefail
cd /root/loxberry-ci
trap 'rc=$?; printf "%s\n" "$rc" > install.status' EXIT
exec >install.log 2>&1
export TERM=xterm COLUMNS=100 LINES=30 DEBIAN_FRONTEND=noninteractive
# Installer must not block on APT confirmation in this disposable VM.
printf 'APT::Get::Assume-Yes "true";\n' > /etc/apt/apt.conf.d/99-loxberry-ci

# The upstream installer expects to clone the official repository. Redirect only
# its clone command to a bundle of the exact source commit being tested.
old='git clone https://github.com/LoxBerry-Project/Loxberry.git -b $BRANCH'
[[ $(grep -Fc "$old" installer.sh) == 1 ]]
sed -i 's|git clone https://github.com/LoxBerry-Project/Loxberry.git -b \$BRANCH|git clone /root/loxberry-ci/source.bundle -b "$BRANCH" Loxberry|' installer.sh
bash installer.sh -b ci-source

test -s /opt/loxberry/config/system/general.json
expected=$(cat expected-sha)
actual=$(git -c safe.directory=/opt/loxberry -C /opt/loxberry rev-parse HEAD)
[[ "$actual" == "$expected" ]]
# Preserve the tested revision rather than automatically installing a release.
rm -f /opt/loxberry/config/system/do_lbupdate
systemctl disable --now apt-daily.timer apt-daily-upgrade.timer || true
# Disable only Core automatic updates; leave cron available for integration tests.
config=/opt/loxberry/config/system/general.json
jq ' .Update.Installtype = "none" ' "$config" > general-ci.json
cat general-ci.json > "$config"
rm general-ci.json
printf 'Installed Core commit: %s\n' "$actual"
