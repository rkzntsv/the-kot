#!/bin/zsh
# Creates a self-signed code signing certificate "LayoutSwitcher Local Signing" in the login keychain.
# Ad-hoc signatures change with every build, so macOS forgets the "Override System Protections" permission
# after each update. With a fixed certificate every build is the same app to macOS and the permission stays.
# Remove later: Keychain Access → login → My Certificates → "LayoutSwitcher Local Signing" → Delete.
set -euo pipefail

NAME="LayoutSwitcher Local Signing"
KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"

if security find-certificate -c "$NAME" "$KEYCHAIN" >/dev/null 2>&1; then
    echo "Signing certificate \"$NAME\" already exists."
    exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
password=$(openssl rand -hex 16)

cat > "$work/cert.cnf" <<EOF
[req]
distinguished_name = dn
x509_extensions = ext
prompt = no
[dn]
CN = $NAME
[ext]
basicConstraints = critical, CA:false
keyUsage = critical, digitalSignature
extendedKeyUsage = critical, codeSigning
EOF

openssl req -x509 -newkey rsa:2048 -nodes -days 3650 \
    -config "$work/cert.cnf" -keyout "$work/key.pem" -out "$work/cert.pem" 2>/dev/null
# The legacy algorithms are what the macOS keychain can import.
openssl pkcs12 -export -legacy -name "$NAME" -passout "pass:$password" \
    -inkey "$work/key.pem" -in "$work/cert.pem" -out "$work/identity.p12" 2>/dev/null
# -T lets codesign use the key without a password prompt on every build.
security import "$work/identity.p12" -k "$KEYCHAIN" -P "$password" -T /usr/bin/codesign >/dev/null

echo "Created signing certificate \"$NAME\"."
