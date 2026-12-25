#!/usr/bin/env bash
# Assertions run on the real installed system after a reboot.
set -euo pipefail
export LBHOMEDIR=/opt/loxberry
export PERL5LIB="$LBHOMEDIR/libs/perllib"
export PYTHONPATH="$LBHOMEDIR/libs/pythonlib"
cd "$LBHOMEDIR"

check() { printf '\n:: %s\n' "$*"; }
check 'Exact Core commit and Debian version'
[[ $(git -c safe.directory="$LBHOMEDIR" rev-parse HEAD) == "$(cat /root/loxberry-ci/expected-sha)" ]]
. /etc/os-release
[[ "$VERSION_ID" == 13 ]]
getent passwd loxberry >/dev/null
jq -e 'type == "object"' config/system/general.json >/dev/null

check 'System services'
# Wait for the oneshot LoxBerry initializer to finish after reboot.
for attempt in {1..60}; do
    if systemctl is-active --quiet loxberry.service && systemctl is-active --quiet apache2.service && systemctl is-active --quiet mosquitto.service; then
        break
    fi
    sleep 5
done
systemctl is-active loxberry.service apache2.service mosquitto.service
systemctl is-active --quiet loxberry.service
systemctl is-active --quiet apache2.service
systemctl is-active --quiet mosquitto.service
apache2ctl configtest

check 'HTTP and actual Perl CGI execution'
curl --fail --silent --show-error --max-time 30 http://127.0.0.1/ -o /root/loxberry-ci/http-home.html
grep -qi 'loxberry' /root/loxberry-ci/http-home.html
curl --fail --silent --show-error --location --insecure --max-time 60 http://127.0.0.1/admin/system/index.cgi -o /root/loxberry-ci/http-admin.html
grep -qi 'loxberry' /root/loxberry-ci/http-admin.html

check 'Installed SDKs as loxberry user'
runuser -u loxberry -- env LBHOMEDIR="$LBHOMEDIR" PERL5LIB="$PERL5LIB" perl -MLoxBerry::System -e 'print "Perl SDK loaded\n"'
runuser -u loxberry -- env LBHOMEDIR="$LBHOMEDIR" PYTHONPATH="$PYTHONPATH" python3 -c 'from loxberry import system; print("Python SDK loaded")'
php -v
php -l libs/phplib/loxberry_web.php

check 'Real MQTT publish/subscribe round trip'
user=$(jq -r '.Mqtt.Brokeruser // ""' config/system/general.json)
pass=$(jq -r '.Mqtt.Brokerpass // ""' config/system/general.json)
port=$(jq -r '.Mqtt.Brokerport // 1883' config/system/general.json)
args=(-h 127.0.0.1 -p "$port")
if [[ -n "$user" ]]; then args+=(-u "$user" -P "$pass"); fi
topic="ci/integration/$(cat /proc/sys/kernel/random/uuid)"
payload="loxberry-integration-ok"
mosquitto_pub "${args[@]}" -q 1 -t "$topic" -m "$payload" -r
received=$(mosquitto_sub "${args[@]}" -q 1 -t "$topic" -C 1 -W 15)
mosquitto_pub "${args[@]}" -t "$topic" -r -n
[[ "$received" == "$payload" ]]

check 'All integration smoke tests passed'
