#!/bin/bash
# ElvisHostCloud — installation en une commande (source principale : GitHub, secours : maj.evostudio.fr)
#   Serveur Linux : curl -fsSL https://raw.githubusercontent.com/elviskouame777/elvishostcloud-releases/main/install.sh | sudo bash
#   Mac           : même commande, sans sudo (installateur .pkg fourni par le serveur maj.evostudio.fr)
set -euo pipefail
GH_RAW="https://raw.githubusercontent.com/elviskouame777/elvishostcloud-releases/main"
SECOURS="https://maj.evostudio.fr/cloudhost"
T=$(mktemp); trap 'rm -f "$T"' EXIT
fetch() { curl -fsSL --connect-timeout 15 "$GH_RAW/$1" -o "$T" && [ -s "$T" ] || { echo "GitHub injoignable : serveur de secours."; curl -fsSL --connect-timeout 15 "$SECOURS/$1" -o "$T"; }; }
case "$(uname -s)" in
  Linux)
    fetch install-linux.sh
    if [ "$(id -u)" = 0 ]; then bash "$T" "$@"; else sudo bash "$T" "$@"; fi ;;
  Darwin)
    curl -fsSL --connect-timeout 15 "$SECOURS/install.sh" -o "$T"; bash "$T" "$@" ;;
  *)
    echo "Sous Windows, dans PowerShell : irm $SECOURS/install.ps1 | iex"; exit 1 ;;
esac
