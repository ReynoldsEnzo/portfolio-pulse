#!/usr/bin/env bash
set -euo pipefail

KEYSTORE_PATH="android/app/upload-keystore.jks"
PROPS_PATH="android/key.properties"

if [ -f "$KEYSTORE_PATH" ]; then
  echo "Keystore already exists at $KEYSTORE_PATH"
  exit 1
fi

read -rsp "Mot de passe du keystore (min 6 car.) : " STORE_PASS
echo
read -rsp "Mot de passe de la clé (Entrée = identique) : " KEY_PASS
echo
KEY_PASS="${KEY_PASS:-$STORE_PASS}"

keytool -genkey -v \
  -keystore "$KEYSTORE_PATH" \
  -keyalg RSA \
  -keysize 4096 \
  -validity 10000 \
  -alias portfolio-pulse \
  -storepass "$STORE_PASS" \
  -keypass "$KEY_PASS" \
  -dname "CN=Portfolio Pulse, OU=Mobile, O=Portfolio Pulse, L=Paris, C=FR"

cat > "$PROPS_PATH" <<EOF
storePassword=$STORE_PASS
keyPassword=$KEY_PASS
keyAlias=portfolio-pulse
storeFile=upload-keystore.jks
EOF

echo "✓ Keystore généré dans $KEYSTORE_PATH et configuré dans $PROPS_PATH (tous deux ignorés par Git)."
echo "Empreinte SHA-1 pour Google Cloud OAuth :"
keytool -list -v -keystore "$KEYSTORE_PATH" -alias portfolio-pulse -storepass "$STORE_PASS" | grep SHA1:
