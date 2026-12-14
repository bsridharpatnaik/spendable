#!/bin/sh
# Makes the app's signing key in ~/pfm-keys, outside the public repo (D23, NFR-OSS-01).
# Back that folder up: without the key, an update can't install over the app, and changing
# keys means backup → uninstall → reinstall → restore.
set -e
dir="$HOME/pfm-keys"
if [ -e "$dir/key.properties" ]; then echo "$dir/key.properties already exists; not replacing it."; exit 1; fi
keytool=$(command -v keytool || echo "$(/usr/libexec/java_home)/bin/keytool")
umask 077
mkdir -p "$dir" && chmod 700 "$dir"
printf 'Choose a password for the signing key (6+ characters): '; stty -echo; read -r PFM_KEY_PASS; stty echo; echo
printf 'Type it again: '; stty -echo; read -r again; stty echo; echo
if [ "$PFM_KEY_PASS" != "$again" ] || [ ${#PFM_KEY_PASS} -lt 6 ]; then echo "Passwords differ or are too short."; exit 1; fi
export PFM_KEY_PASS
"$keytool" -genkeypair -keystore "$dir/pfm-release.jks" -storetype PKCS12 -alias pfm -keyalg RSA -keysize 2048 \
  -validity 10000 -dname "CN=Personal Finance Manager" -storepass:env PFM_KEY_PASS -keypass:env PFM_KEY_PASS
printf 'storeFile=%s\nstorePassword=%s\nkeyAlias=pfm\nkeyPassword=%s\n' "$dir/pfm-release.jks" "$PFM_KEY_PASS" "$PFM_KEY_PASS" \
  > "$dir/key.properties"
echo "Done: $dir/pfm-release.jks and $dir/key.properties. Back up $dir somewhere safe (not in the repo)."
