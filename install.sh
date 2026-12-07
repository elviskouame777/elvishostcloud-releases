#!/bin/bash
# ElvisHostCloud — installation en une commande sur Mac (et sur un serveur Linux : voir install-linux.sh) :
#   curl -fsSL https://raw.githubusercontent.com/elviskouame777/elvishostcloud-releases/main/install.sh | bash   (ou https://up.egs.ci/cloudhost/install.sh, ou https://maj.evostudio.fr/cloudhost/install.sh)
# Télécharge le dernier installateur, vérifie son empreinte, l'installe, puis ouvre l'application.
set -euo pipefail
BASE="https://maj.evostudio.fr/cloudhost"   # installateur Mac (.pkg) : up.egs.ci et maj.evostudio.fr, la plus récente l'emporte
UP="https://up.egs.ci/cloudhost"
GH_RAW="https://raw.githubusercontent.com/elviskouame777/elvishostcloud-releases/main"
# Serveur Linux (VPS) : édition Serveur, installée par install-linux.sh (GitHub d'abord, puis up.egs.ci, puis maj.evostudio.fr)
if [ "$(uname -s)" = "Linux" ]; then
  T=$(mktemp); trap 'rm -f "$T"' EXIT
  { curl -fsSL --connect-timeout 15 "$GH_RAW/install-linux.sh" -o "$T" && [ -s "$T" ]; } || { echo "GitHub injoignable : serveur de secours."; { curl -fsSL --connect-timeout 15 "$UP/install-linux.sh" -o "$T" && [ -s "$T" ]; } || curl -fsSL --connect-timeout 15 "$BASE/install-linux.sh" -o "$T"; }
  if [ "$(id -u)" = 0 ]; then bash "$T" "$@"; else sudo bash "$T" "$@"; fi
  exit $?
fi
if [ "$(uname -s)" != "Darwin" ]; then echo "Ce script est pour Mac et Linux. Sous Windows, dans PowerShell : irm $BASE/install.ps1 | iex"; exit 1; fi
B=$(printf '\033[1m'); G=$(printf '\033[32m'); R=$(printf '\033[31m'); N=$(printf '\033[0m')
echo; echo "${B}ElvisHostCloud${N} — Chez vous, à l'abri"; echo
YML=""; V=""; SRC=""
for S in "$UP" "$BASE"; do
  Y1=$(curl -fsSL --connect-timeout 15 "$S/latest-mac.yml" 2>/dev/null) || continue
  V1=$(printf '%s\n' "$Y1" | awk '/^version:/{print $2; exit}')
  [ -n "$V1" ] || continue
  if [ -z "$V" ] || [ "$(printf '%s\n%s\n' "$V" "$V1" | sort -V | tail -1)" != "$V" ]; then YML="$Y1"; V="$V1"; SRC="$S"; fi
done
[ -n "$YML" ] || { echo "${R}Serveurs de mise à jour injoignables.${N}"; exit 1; }
PKG=$(printf '%s\n' "$YML" | awk '/^pkgUrl:/{print $2; exit}')
SHA=$(printf '%s\n' "$YML" | awk '/^pkgSha512:/{print $2; exit}')
[ -n "$PKG" ] && [ -n "$SHA" ] || { echo "${R}Installateur introuvable sur le serveur.${N}"; exit 1; }
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
echo "→ Téléchargement de la version $V…"
curl -fL --progress-bar "$SRC/$PKG" -o "$TMP/ElvisHostCloud.pkg" || { [ "$SRC" != "$BASE" ] && curl -fL --progress-bar "$BASE/$PKG" -o "$TMP/ElvisHostCloud.pkg"; }
echo "→ Vérification du fichier…"
GOT=$(openssl dgst -sha512 -binary "$TMP/ElvisHostCloud.pkg" | base64 | tr -d '\n')
[ "$GOT" = "$SHA" ] || { echo "${R}Fichier abîmé (empreinte différente) : relancez la commande.${N}"; exit 1; }
echo "→ Installation (le mot de passe de votre Mac est demandé)…"
osascript -e 'tell application "CloudHost Pro" to quit' >/dev/null 2>&1 || true
osascript -e 'tell application "ElvisHostCloud" to quit' >/dev/null 2>&1 || true
sudo /usr/sbin/installer -pkg "$TMP/ElvisHostCloud.pkg" -target / >/dev/null
APP="/Applications/ElvisHostCloud.app"; [ -d "$APP" ] || APP="/Applications/CloudHost Pro.app"
open "$APP" || true
echo
echo "${G}✓ ElvisHostCloud $V est installé.${N}"
command -v elvis >/dev/null 2>&1 && echo "  La commande ${B}elvis${N} est disponible : tapez « elvis » pour la liste des commandes."
echo
