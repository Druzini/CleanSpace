#!/usr/bin/env bash
# Creates a self-signed "CleanSpace Development" code-signing identity in your
# login keychain. Builds signed with it keep the same identity, so macOS
# remembers permissions (Calendar, Accessibility, Automation) between builds.
#
# Run it yourself once:   scripts/make-dev-cert.sh
# macOS asks for your password to trust the certificate for code signing.
# Remove later in Keychain Access ▸ login ▸ My Certificates ▸ "CleanSpace Development".
set -euo pipefail

NAME="CleanSpace Development"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-identity -v -p codesigning | grep -q "$NAME"; then
  echo "✓ \"$NAME\" already exists"
  exit 0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
PASS="$(openssl rand -hex 16)"

cat > "$TMP/cert.cnf" <<CNF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
basicConstraints = critical, CA:false
CNF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
  -keyout "$TMP/key.pem" -out "$TMP/cert.pem" -config "$TMP/cert.cnf" 2>/dev/null

# OpenSSL 3 defaults to a PKCS#12 format macOS can't import; -legacy fixes that.
LEGACY=""
openssl version | grep -q "^OpenSSL 3" && LEGACY="-legacy"
openssl pkcs12 -export $LEGACY -inkey "$TMP/key.pem" -in "$TMP/cert.pem" \
  -name "$NAME" -out "$TMP/id.p12" -passout "pass:$PASS"

security import "$TMP/id.p12" -k "$KEYCHAIN" -P "$PASS" -T /usr/bin/codesign
echo "▸ Trusting the certificate for code signing (macOS will ask for your password)"
security add-trusted-cert -p codeSign -k "$KEYCHAIN" "$TMP/cert.pem"

security find-identity -v -p codesigning | grep "$NAME"
echo "✓ Done. scripts/build-app.sh now signs with \"$NAME\" automatically."
echo "  The first launch after switching asks for permissions once more; after that they stick."
