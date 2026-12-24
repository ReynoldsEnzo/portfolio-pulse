#!/usr/bin/env bash
set -euo pipefail

umask 077

KEYSTORE_PATH="android/app/upload-keystore.jks"
PROPS_PATH="android/key.properties"

cleanup() {
  unset STORE_PASS KEY_PASS
}
trap cleanup EXIT

if [ -f "$KEYSTORE_PATH" ]; then
  echo "Keystore already exists at $KEYSTORE_PATH"
  exit 1
fi

read -rsp "Mot de passe du keystore (min 6 car.) : " STORE_PASS
echo
if [ "${#STORE_PASS}" -lt 6 ]; then
  echo "Erreur : le mot de passe du keystore doit contenir au moins 6 caractères." >&2
  exit 1
fi

read -rsp "Mot de passe de la clé (Entrée = identique) : " KEY_PASS
echo
KEY_PASS="${KEY_PASS:-$STORE_PASS}"

export STORE_PASS KEY_PASS

keytool -genkey -v \
  -keystore "$KEYSTORE_PATH" \
  -keyalg RSA \
  -keysize 4096 \
  -validity 10000 \
  -alias portfolio-pulse \
  -storepass:env STORE_PASS \
  -keypass:env KEY_PASS \
  -dname "CN=Portfolio Pulse, OU=Mobile, O=Portfolio Pulse, L=Paris, C=FR"

chmod 600 "$KEYSTORE_PATH"

printf 'storePassword=%s\nkeyPassword=%s\nkeyAlias=portfolio-pulse\nstoreFile=upload-keystore.jks\n' \
  "$STORE_PASS" "$KEY_PASS" > "$PROPS_PATH"
chmod 600 "$PROPS_PATH"

echo "✓ Keystore généré dans $KEYSTORE_PATH et configuré dans $PROPS_PATH (tous deux ignorés par Git)."
echo "Empreinte SHA-1 pour Google Cloud OAuth :"
keytool -list -v \
  -keystore "$KEYSTORE_PATH" \
  -alias portfolio-pulse \
  -storepass:env STORE_PASS | grep SHA1:
