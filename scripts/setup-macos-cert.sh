#!/usr/bin/env bash
# Creates a local self-signed Code Signing certificate in the macOS login keychain
# so LinkMyDroid builds carry a consistent personal signature across rebuilds
# (keeping macOS Bluetooth, Local Network, and Finder Extension permissions stable).
set -euo pipefail

CERT_NAME="${1:-LinkMyDroid Local Signing}"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null | grep -Fq "\"$CERT_NAME\""; then
  echo "Certificate '$CERT_NAME' already exists in login keychain."
  security find-identity -v -p codesigning "$KEYCHAIN" | grep -F "\"$CERT_NAME\""
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

cat > "$TMP/cert.cfg" <<EOF
[ req ]
default_bits       = 2048
distinguished_name = req_dn
x509_extensions    = v3_codesign
prompt             = no

[ req_dn ]
CN = $CERT_NAME
O  = Kenny
OU = LinkMyDroid

[ v3_codesign ]
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes \
  -keyout "$TMP/key.pem" \
  -out "$TMP/cert.pem" \
  -days 3650 \
  -config "$TMP/cert.cfg" 2>/dev/null

PASS="$(openssl rand -hex 16)"
openssl pkcs12 -export \
  -inkey "$TMP/key.pem" \
  -in "$TMP/cert.pem" \
  -out "$TMP/cert.p12" \
  -passout "pass:$PASS"

security import "$TMP/cert.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign -T /usr/bin/security
security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

echo "Installed and trusted local code signing certificate: $CERT_NAME"
security find-identity -v -p codesigning "$KEYCHAIN" | grep -F "\"$CERT_NAME\"" || true
