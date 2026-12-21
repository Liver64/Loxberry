#!/bin/bash
# mqtt-cert-handler.sh — MQTT TLS certificate management for LoxBerry
# Called by mqtt-handler.pl (runs as root via sudo)
# Usage: mqtt-cert-handler.sh create|revoke|status

MQTT_TLS_DIR="/etc/mosquitto/tls"
CA_KEY="${MQTT_TLS_DIR}/ca.key"
CA_CERT="${MQTT_TLS_DIR}/ca.crt"
SERVER_KEY="${MQTT_TLS_DIR}/server.key"
SERVER_CERT="${MQTT_TLS_DIR}/server.crt"
SERVER_CSR="${MQTT_TLS_DIR}/server.csr"

# Print a JSON error and abort. The message must not contain double quotes.
fail() {
    echo "{\"success\":false,\"error\":\"$1\"}"
    exit 1
}

create_cert() {
    mkdir -p "${MQTT_TLS_DIR}" || fail "Cannot create ${MQTT_TLS_DIR}"

    HOSTNAME=$(hostname -f 2>/dev/null || hostname)
    LOCAL_IP=$(ip route get 1 2>/dev/null | awk 'NR==1{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}')

    # Build everything in a temporary directory first. Only if all openssl
    # steps succeed and the server certificate verifies against the new CA
    # are the files moved to ${MQTT_TLS_DIR}. A failed run therefore never
    # leaves a half-created set behind (e.g. keys without certificates),
    # which would keep Mosquitto from starting.
    WORK_DIR=$(mktemp -d /tmp/mqtt_cert.XXXXXX) || fail "Cannot create temporary directory"
    trap 'rm -rf "${WORK_DIR}"' EXIT
    W_CA_KEY="${WORK_DIR}/ca.key"
    W_CA_CERT="${WORK_DIR}/ca.crt"
    W_SERVER_KEY="${WORK_DIR}/server.key"
    W_SERVER_CERT="${WORK_DIR}/server.crt"
    W_SERVER_CSR="${WORK_DIR}/server.csr"

    # MQTT-specific CA (independent of the LoxBerry web CA)
    openssl genrsa -out "${W_CA_KEY}" 2048 2>/dev/null || fail "Creating the CA key failed"

    # 'openssl req' has no -extfile option (only 'openssl x509' has), so the
    # CA extensions are passed via a complete config file.
    CA_CNF="${WORK_DIR}/ca.cnf"
    cat > "${CA_CNF}" << 'CAEXTEOF'
[req]
distinguished_name = req_dn
x509_extensions = v3_ca
prompt = no
[req_dn]
CN = LoxBerry MQTT CA
O = LoxBerry
[v3_ca]
basicConstraints = critical, CA:TRUE
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
CAEXTEOF
    openssl req -new -x509 -days 3650 -sha256 -key "${W_CA_KEY}"         -out "${W_CA_CERT}"         -config "${CA_CNF}" -extensions v3_ca 2>/dev/null || fail "Creating the CA certificate failed"

    # Server key — no passphrase, required by Mosquitto
    openssl genrsa -out "${W_SERVER_KEY}" 2048 2>/dev/null || fail "Creating the server key failed"

    # SAN extension config
    EXT_FILE="${WORK_DIR}/server.cnf"
    cat > "${EXT_FILE}" << EXTEOF
[req]
distinguished_name = req_dn
req_extensions = v3_req
prompt = no
[req_dn]
CN = ${HOSTNAME}
O = LoxBerry MQTT
[v3_req]
subjectAltName = @alt_names
[alt_names]
DNS.1 = localhost
DNS.2 = ${HOSTNAME}
IP.1 = 127.0.0.1
EXTEOF
    [ -n "${LOCAL_IP}" ] && echo "IP.2 = ${LOCAL_IP}" >> "${EXT_FILE}"

    openssl req -new -key "${W_SERVER_KEY}"         -out "${W_SERVER_CSR}"         -config "${EXT_FILE}" 2>/dev/null || fail "Creating the server certificate request failed"

    openssl x509 -req -in "${W_SERVER_CSR}"         -CA "${W_CA_CERT}" -CAkey "${W_CA_KEY}" -CAcreateserial         -out "${W_SERVER_CERT}"         -days 3650 -sha256         -extfile "${EXT_FILE}" -extensions v3_req 2>/dev/null || fail "Signing the server certificate failed"

    openssl verify -CAfile "${W_CA_CERT}" "${W_SERVER_CERT}" >/dev/null 2>&1         || fail "The new server certificate does not verify against the new CA"

    chmod 644 "${W_CA_CERT}" "${W_SERVER_CERT}"
    chmod 640 "${W_CA_KEY}" "${W_SERVER_KEY}"
    # mosquitto service (user: mosquitto) needs to read the key
    chown root:mosquitto "${W_CA_KEY}" "${W_SERVER_KEY}" 2>/dev/null || true

    mv -f "${W_CA_KEY}" "${CA_KEY}"         && mv -f "${W_CA_CERT}" "${CA_CERT}"         && mv -f "${W_SERVER_KEY}" "${SERVER_KEY}"         && mv -f "${W_SERVER_CERT}" "${SERVER_CERT}"         || fail "Moving the certificates to ${MQTT_TLS_DIR} failed"

    echo '{"success":true}'
}

revoke_cert() {
    if [ ! -f "${SERVER_CERT}" ]; then
        echo '{"success":false,"error":"No certificate found"}'
        exit 0
    fi
    rm -f "${CA_KEY}" "${CA_CERT}" "${SERVER_KEY}" "${SERVER_CERT}" "${SERVER_CSR}"
    echo '{"success":true}'
}

status_cert() {
    if [ ! -f "${SERVER_CERT}" ]; then
        echo '{"exists":false}'
        exit 0
    fi
    EXPIRY=$(openssl x509 -enddate -noout -in "${SERVER_CERT}" 2>/dev/null | cut -d= -f2)
    if openssl x509 -checkend 86400 -noout -in "${SERVER_CERT}" >/dev/null 2>&1; then
        VALID="true"
    else
        VALID="false"
    fi
    printf '{"exists":true,"valid":%s,"expiry":"%s"}\n' "${VALID}" "${EXPIRY}"
}

case "$1" in
    create) create_cert ;;
    revoke) revoke_cert ;;
    status) status_cert ;;
    *) echo '{"success":false,"error":"Unknown action"}'; exit 1 ;;
esac
