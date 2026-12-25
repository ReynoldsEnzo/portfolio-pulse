#!/usr/bin/env bash
set -euo pipefail

umask 077

KEYSTORE_PATH="android/app/upload-keystore.jks"
PROPS_PATH="android/key.properties"
KEY_ALIAS="portfolio-pulse"

cleanup() {
  unset STORE_PASS STORE_PASS_CONFIRM KEY_PASS KEY_ALIAS
}
trap cleanup EXIT

escape_java_property_bash() {
  local value="$1"
  local out=""
  local i len ch
  len=${#value}
  for ((i = 0; i < len; i++)); do
    ch="${value:i:1}"
    case "$ch" in
      '\') out+='\\' ;;
      $'\t') out+='\t' ;;
      $'\n') out+='\n' ;;
      $'\r') out+='\r' ;;
      $'\f') out+='\f' ;;
      '='|':'|'#'|'!') out+="\\$ch" ;;
      ' ')
        if [ "$i" -eq 0 ]; then
          out+='\ '
        else
          out+=' '
        fi
        ;;
      *) out+="$ch" ;;
    esac
  done
  printf '%s' "$out"
}

write_key_properties() {
  if command -v python3 >/dev/null 2>&1; then
    python3 - <<'PY' > "$PROPS_PATH"
import os

def escape_java_property(value: str) -> str:
    out = []
    for i, ch in enumerate(value):
        code = ord(ch)
        if ch == '\\':
            out.append('\\\\')
        elif ch == '\t':
            out.append('\\t')
        elif ch == '\n':
            out.append('\\n')
        elif ch == '\r':
            out.append('\\r')
        elif ch == '\f':
            out.append('\\f')
        elif ch in ('=', ':', '#', '!'):
            out.append('\\' + ch)
        elif ch == ' ' and i == 0:
            out.append('\\ ')
        elif code < 0x20 or code > 0x7E:
            u16 = ch.encode('utf-16-be')
            for j in range(0, len(u16), 2):
                unit = (u16[j] << 8) | u16[j + 1]
                out.append(f'\\u{unit:04x}')
        else:
            out.append(ch)
    return ''.join(out)

print(f"storePassword={escape_java_property(os.environ['STORE_PASS'])}")
print(f"keyPassword={escape_java_property(os.environ['KEY_PASS'])}")
print(f"keyAlias={escape_java_property(os.environ['KEY_ALIAS'])}")
print("storeFile=upload-keystore.jks")
PY
  else
    local esc_store esc_key esc_alias
    esc_store="$(escape_java_property_bash "$STORE_PASS")"
    esc_key="$(escape_java_property_bash "$KEY_PASS")"
    esc_alias="$(escape_java_property_bash "$KEY_ALIAS")"
    printf 'storePassword=%s\nkeyPassword=%s\nkeyAlias=%s\nstoreFile=upload-keystore.jks\n' \
      "$esc_store" "$esc_key" "$esc_alias" > "$PROPS_PATH"
  fi
}

if [ -f "$KEYSTORE_PATH" ]; then
  echo "Keystore already exists at $KEYSTORE_PATH"
  exit 1
fi

IFS= read -rsp "Mot de passe du keystore PKCS12 (min 6 car.) : " STORE_PASS
echo
if [ "${#STORE_PASS}" -lt 6 ]; then
  echo "Erreur : le mot de passe du keystore doit contenir au moins 6 caractères." >&2
  exit 1
fi

IFS= read -rsp "Confirmez le mot de passe du keystore : " STORE_PASS_CONFIRM
echo
if [ "$STORE_PASS" != "$STORE_PASS_CONFIRM" ]; then
  echo "Erreur : les mots de passe ne correspondent pas." >&2
  exit 1
fi

# JDK 9+/21 PKCS12 keystores do not support a distinct -keypass (keytool ignores
# a different -keypass and encrypts the key with -storepass). Keep KEY_PASS
# identical to STORE_PASS so android/key.properties always matches the keystore.
KEY_PASS="$STORE_PASS"

export STORE_PASS KEY_PASS KEY_ALIAS

keytool -genkeypair -v \
  -storetype PKCS12 \
  -keystore "$KEYSTORE_PATH" \
  -keyalg RSA \
  -keysize 4096 \
  -validity 10000 \
  -alias "$KEY_ALIAS" \
  -storepass:env STORE_PASS \
  -keypass:env KEY_PASS \
  -dname "CN=Portfolio Pulse, OU=Mobile, O=Portfolio Pulse, L=Paris, C=FR"

chmod 600 "$KEYSTORE_PATH"

write_key_properties
chmod 600 "$PROPS_PATH"

echo "✓ Keystore PKCS12 généré dans $KEYSTORE_PATH et configuré dans $PROPS_PATH (tous deux ignorés par Git)."
echo "  Note CI : utilisez le même mot de passe pour ANDROID_KEYSTORE_PASSWORD et ANDROID_KEY_PASSWORD (PKCS12)."
echo "Empreinte SHA-1 pour Google Cloud OAuth :"
keytool -list -v \
  -storetype PKCS12 \
  -keystore "$KEYSTORE_PATH" \
  -alias "$KEY_ALIAS" \
  -storepass:env STORE_PASS | grep SHA1:
