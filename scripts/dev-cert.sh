#!/bin/bash
# make dev-cert (docs/09 §1.2): create a stable, local, self-signed code-signing identity named
# "Magic Touch Dev", so Debug builds keep the same signature and macOS keeps the app's
# Accessibility grant across rebuilds.
#
# The identity lives in its own keychain, ~/Library/Keychains/magictouch-dev.keychain-db, with a
# fixed password. That is what makes the whole flow non-interactive: codesign may use the key
# without a "codesign wants to access key" dialog, and nothing asks for the login password.
# The certificate is trusted by nobody and only signs local Debug builds.
#
# Idempotent: it does nothing when the identity already exists. `--remove` deletes it.
set -euo pipefail

NAME="Magic Touch Dev"
KEYCHAIN="$HOME/Library/Keychains/magictouch-dev.keychain-db"
PASSWORD="magictouch-dev"   # protects only this throwaway signing key

keychains() { security list-keychains -d user | sed -e 's/^ *"//' -e 's/"$//'; }

if [[ "${1:-}" == "--remove" ]]; then
  if [[ -f "$KEYCHAIN" ]]; then
    security delete-keychain "$KEYCHAIN"
    echo "✔ removed $KEYCHAIN"
  else
    echo "nothing to remove"
  fi
  exit 0
fi

if [[ -f "$KEYCHAIN" ]]; then
  security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"
  if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    SHA=$(security find-certificate -c "$NAME" -Z "$KEYCHAIN" | awk '/SHA-1/{print $3}')
    echo "✔ \"$NAME\" already exists ($SHA) in $KEYCHAIN"
    keychains | grep -qF "$KEYCHAIN" || security list-keychains -d user -s $(keychains) "$KEYCHAIN"
    exit 0
  fi
else
  security create-keychain -p "$PASSWORD" "$KEYCHAIN"
fi
security set-keychain-settings "$KEYCHAIN"   # no auto-lock timeout
security unlock-keychain -p "$PASSWORD" "$KEYCHAIN"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/cert.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = ext
prompt = no
[ dn ]
CN = $NAME
O = Magic Touch local development
[ ext ]
basicConstraints = critical,CA:false
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF
# /usr/bin/openssl (LibreSSL) writes PKCS#12 files that `security import` reads.
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -config "$WORK/cert.cnf" \
  -keyout "$WORK/key.pem" -out "$WORK/cert.pem" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$WORK/key.pem" -in "$WORK/cert.pem" -name "$NAME" \
  -out "$WORK/identity.p12" -passout pass:"$PASSWORD"
security import "$WORK/identity.p12" -k "$KEYCHAIN" -P "$PASSWORD" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PASSWORD" "$KEYCHAIN" >/dev/null

# Put the keychain in the user's search list (keeping the existing ones) so codesign finds it.
keychains | grep -qF "$KEYCHAIN" || security list-keychains -d user -s $(keychains) "$KEYCHAIN"

SHA=$(security find-certificate -c "$NAME" -Z "$KEYCHAIN" | awk '/SHA-1/{print $3}')
echo "✔ created \"$NAME\" ($SHA) in $KEYCHAIN"
echo "  Debug builds now sign with it automatically (make build). Grant Accessibility once with make grant."
