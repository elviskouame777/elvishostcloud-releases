#!/bin/bash
# ElvisHostCloud — édition Serveur Linux (VPS Ubuntu 22.04 / 24.04, Debian 12 ; x86_64 et arm64).
#   curl -fsSL https://raw.githubusercontent.com/elviskouame777/elvishostcloud-releases/main/install.sh | sudo bash
#   (secours : curl -fsSL https://maj.evostudio.fr/cloudhost/install.sh | sudo bash)
# Installe : Docker Engine, Caddy (HTTPS automatique), ElvisHostCloud dans /opt/elvishostcloud, un compte de service
# « elvishost » (données dans /var/lib/elvishost), le service systemd « elvishostcloud » et la commande « elvishost ».
# Relancer le script met simplement à jour (les données sont gardées).
set -euo pipefail
# Source principale : GitHub Releases ; secours : maj.evostudio.fr (ELVIS_BASE impose un autre serveur)
GH_RAW="https://raw.githubusercontent.com/elviskouame777/elvishostcloud-releases/main"
GH_DL="https://github.com/elviskouame777/elvishostcloud-releases/releases/latest/download"
SECOURS="https://maj.evostudio.fr/cloudhost"
BASE="${ELVIS_BASE:-$GH_DL}"
APP=/opt/elvishostcloud
HOME_DIR=/var/lib/elvishost
DATA="$HOME_DIR/data"
SVC=elvishostcloud
USER_NAME=elvishost
B=$(printf '\033[1m'); G=$(printf '\033[32m'); R=$(printf '\033[31m'); Y=$(printf '\033[33m'); N=$(printf '\033[0m')
step() { echo "${B}→${N} $*"; }
die() { echo "${R}✗ $*${N}" >&2; exit 1; }

[ "$(uname -s)" = "Linux" ] || die "Ce script est pour un serveur Linux."
[ "$(id -u)" = 0 ] || die "Lancez-le en administrateur : curl -fsSL $GH_RAW/install.sh | sudo bash"
. /etc/os-release 2>/dev/null || true
case "${ID:-}:${ID_LIKE:-}" in ubuntu:*|debian:*|*:*debian*|*:*ubuntu*) ;; *) die "Système non pris en charge (${PRETTY_NAME:-inconnu}) : Ubuntu 22.04/24.04 ou Debian 12.";; esac
case "$(uname -m)" in x86_64|amd64) ARCH=x64 ;; aarch64|arm64) ARCH=arm64 ;; *) die "Processeur non pris en charge : $(uname -m)";; esac
command -v systemctl >/dev/null || die "systemd est nécessaire."

echo; echo "${B}ElvisHostCloud${N} — édition Serveur Linux"; echo
export DEBIAN_FRONTEND=noninteractive

step "Paquets du système…"
apt-get update -qq
# Bibliothèques d'Electron (noms « t64 » sur Ubuntu 24.04), outils d'archives, pare-feu
pkg() { for p in "$@"; do if apt-cache show "$p" >/dev/null 2>&1; then echo "$p"; return; fi; done; }
LIBS="$(pkg libasound2t64 libasound2) $(pkg libatk1.0-0t64 libatk1.0-0) $(pkg libatk-bridge2.0-0t64 libatk-bridge2.0-0) $(pkg libgtk-3-0t64 libgtk-3-0) $(pkg libcups2t64 libcups2)"
apt-get install -y -qq curl ca-certificates gnupg unzip zip tar ufw jq openssl \
  libnss3 libgbm1 libxss1 libxshmfence1 libdrm2 libxkbcommon0 libxcomposite1 libxdamage1 libxrandr2 libpango-1.0-0 libsecret-1-0 $LIBS >/dev/null

step "Outils des sites (Git, Redis, PostgreSQL, MySQL, bac à sable PHP)…"
# Redis et PostgreSQL du système : ElvisHostCloud lance ses propres instances (127.0.0.1, ses données) ; services par défaut coupés
EXTRA="git python3 bubblewrap xz-utils redis-server postgresql $(pkg libaio1t64 libaio1) libnuma1"
[ "$ARCH" = arm64 ] && EXTRA="$EXTRA $(pkg mysql-server-core-8.0) $(pkg mysql-client-8.0)"   # MySQL officiel x86_64 seulement : arm64 = paquets
apt-get install -y -qq $EXTRA >/dev/null
for s in redis-server postgresql mysql; do systemctl disable --now "$s" >/dev/null 2>&1 || true; done
command -v pg_lsclusters >/dev/null && pg_lsclusters -h 2>/dev/null | awk '$2=="main"{print $1}' | while read -r v; do pg_dropcluster --stop "$v" main >/dev/null 2>&1 || true; done
# MySQL officiel : cherche libaio.so.1, renommée libaio.so.1t64 sur Ubuntu 24.04
for d in /usr/lib/x86_64-linux-gnu /usr/lib/aarch64-linux-gnu; do [ -e "$d/libaio.so.1t64" ] && [ ! -e "$d/libaio.so.1" ] && ln -s libaio.so.1t64 "$d/libaio.so.1"; done

if ! command -v docker >/dev/null; then
  step "Docker Engine (script officiel get.docker.com)…"
  curl -fsSL https://get.docker.com | sh >/dev/null
fi
systemctl enable --now docker >/dev/null 2>&1 || true

if ! command -v caddy >/dev/null; then
  step "Caddy (dépôt officiel)…"
  apt-get install -y -qq debian-keyring debian-archive-keyring apt-transport-https >/dev/null
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/gpg.key | gpg --dearmor --yes -o /usr/share/keyrings/caddy-stable-archive-keyring.gpg
  curl -1sLf https://dl.cloudsmith.io/public/caddy/stable/debian.deb.txt > /etc/apt/sources.list.d/caddy-stable.list
  apt-get update -qq && apt-get install -y -qq caddy >/dev/null
fi
# Caddy garde la configuration envoyée par ElvisHostCloud (--resume) ; en attendant, une page d'attente
mkdir -p /etc/systemd/system/caddy.service.d
cat > /etc/systemd/system/caddy.service.d/elvishost.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/bin/caddy run --environ --resume --config /etc/caddy/Caddyfile
EOF
if ! grep -q ElvisHostCloud /etc/caddy/Caddyfile 2>/dev/null; then
  [ -f /etc/caddy/Caddyfile ] && cp /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.avant-elvishost-$(date +%s)"
  cat > /etc/caddy/Caddyfile <<'EOF'
# ElvisHostCloud : configuration de départ, remplacée par celle du panneau dès son démarrage.
{
  admin 127.0.0.1:2019
}
:80 {
  respond "ElvisHostCloud démarre…" 503
}
EOF
fi
systemctl daemon-reload; systemctl enable caddy >/dev/null 2>&1; systemctl restart caddy

step "Compte de service ${USER_NAME}…"
id "$USER_NAME" >/dev/null 2>&1 || useradd --system --home-dir "$HOME_DIR" --create-home --shell /usr/sbin/nologin "$USER_NAME"
usermod -aG docker "$USER_NAME"
mkdir -p "$DATA"; chown -R "$USER_NAME:$USER_NAME" "$HOME_DIR"; chmod 750 "$HOME_DIR"

step "Téléchargement d'ElvisHostCloud…"
META=$(curl -fsSL --connect-timeout 15 "$BASE/latest-linux.json") || { [ "$BASE" != "$SECOURS" ] && echo "${Y}Serveur principal injoignable : serveur de secours.${N}" && BASE="$SECOURS" && META=$(curl -fsSL --connect-timeout 15 "$BASE/latest-linux.json"); } || die "Serveurs de mise à jour injoignables."
V=$(printf '%s' "$META" | jq -r .version)
URL=$(printf '%s' "$META" | jq -r ".files.\"$ARCH\".url // empty")
SHA=$(printf '%s' "$META" | jq -r ".files.\"$ARCH\".sha256 // empty")
[ -n "$URL" ] && [ -n "$SHA" ] || die "Pas de version pour ce processeur ($ARCH)."
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
curl -fL --progress-bar "$BASE/$URL" -o "$TMP/app.tar.gz" || { [ "$BASE" != "$SECOURS" ] && echo "${Y}Téléchargement impossible : serveur de secours.${N}" && curl -fL --progress-bar "$SECOURS/$URL" -o "$TMP/app.tar.gz"; } || die "Téléchargement impossible."
echo "$SHA  $TMP/app.tar.gz" | sha256sum -c --quiet - || die "Fichier abîmé (empreinte différente) : relancez la commande."
mkdir -p "$TMP/x"; tar -xzf "$TMP/app.tar.gz" -C "$TMP/x"
SRC=$(dirname "$(find "$TMP/x" -maxdepth 2 -type f -name elvishostcloud | head -1)")
[ -x "$SRC/elvishostcloud" ] || die "Archive inattendue."
systemctl stop "$SVC" >/dev/null 2>&1 || true
rm -rf "$APP.old"; [ -d "$APP" ] && mv "$APP" "$APP.old"
mv "$SRC" "$APP"; chown -R root:root "$APP"
# Bac à sable de Chromium : le service n'affiche aucune page web, il est lancé avec --no-sandbox ; on retire le bit setuid inutile
[ -f "$APP/chrome-sandbox" ] && chmod 0755 "$APP/chrome-sandbox"
rm -rf "$APP.old"

step "Service systemd…"
cat > "/etc/systemd/system/$SVC.service" <<EOF
[Unit]
Description=ElvisHostCloud (édition Serveur)
After=network-online.target docker.service caddy.service
Wants=network-online.target docker.service caddy.service

[Service]
User=$USER_NAME
Group=$USER_NAME
SupplementaryGroups=docker
WorkingDirectory=$HOME_DIR
Environment=HOME=$HOME_DIR
Environment=ELVIS_SERVER=1
Environment=CLOUDHOST_NO_BROWSER=1
Environment=CLOUDHOST_DATA=$DATA
ExecStart=$APP/elvishostcloud --no-sandbox --ozone-platform=headless --disable-gpu --disable-dev-shm-usage
Restart=always
RestartSec=5
KillMode=mixed
TimeoutStopSec=40
LimitNOFILE=65536
NoNewPrivileges=true
ProtectSystem=full

[Install]
WantedBy=multi-user.target
EOF

# Mises à jour demandées depuis le panneau : le service dépose « maj-demandee », systemd lance la mise à jour en administrateur
cat > /etc/systemd/system/elvishost-update.path <<EOF
[Unit]
Description=ElvisHostCloud : mise à jour demandée par le panneau
[Path]
PathExists=$DATA/maj-demandee
[Install]
WantedBy=multi-user.target
EOF
cat > /etc/systemd/system/elvishost-update.service <<EOF
[Unit]
Description=ElvisHostCloud : installation de la mise à jour
[Service]
Type=oneshot
ExecStartPre=/bin/rm -f $DATA/maj-demandee
ExecStart=/usr/local/bin/elvishost update
EOF

cat > /usr/local/bin/elvishost <<'EOF'
#!/bin/bash
# Commande d'administration d'ElvisHostCloud sur ce serveur (à lancer avec sudo)
set -euo pipefail
DATA=/var/lib/elvishost/data; SVC=elvishostcloud; GH_RAW="https://raw.githubusercontent.com/elviskouame777/elvishostcloud-releases/main"; SECOURS="https://maj.evostudio.fr/cloudhost"
need_root() { [ "$(id -u)" = 0 ] || { echo "Lancez : sudo elvishost $*"; exit 1; }; }
ip() { curl -fsS --max-time 6 https://1.1.1.1/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p'; }
case "${1:-aide}" in
  code)    need_root code; if [ -s "$DATA/code-installation" ]; then echo "Code d'installation : $(cat "$DATA/code-installation")"; echo "Panneau : https://$(ip)/"; else echo "Le mot de passe du panneau est déjà choisi (pas de code d'installation)."; fi ;;
  status)  systemctl --no-pager status "$SVC" caddy docker | grep -E '●|Active:' ;;
  logs)    journalctl -u "$SVC" -n "${2:-100}" --no-pager -f ;;
  restart) need_root restart; systemctl restart "$SVC"; echo "ElvisHostCloud redémarré." ;;
  update)  need_root update; T=$(mktemp); trap 'rm -f "$T"' EXIT; if [ -n "${ELVIS_BASE:-}" ]; then curl -fsSL "$ELVIS_BASE/install.sh" -o "$T"; else curl -fsSL --connect-timeout 15 "$GH_RAW/install.sh" -o "$T" || curl -fsSL --connect-timeout 15 "$SECOURS/install.sh" -o "$T"; fi; bash "$T" ;;
  version) cat /opt/elvishostcloud/resources/app-version 2>/dev/null || echo inconnue ;;
  uninstall)
    need_root uninstall
    read -r -p "Désinstaller ElvisHostCloud ? Les données de $DATA sont gardées. [o/N] " a; [ "$a" = o ] || exit 0
    systemctl disable --now "$SVC" elvishost-update.path 2>/dev/null || true; rm -f "/etc/systemd/system/$SVC.service" /etc/systemd/system/elvishost-update.* /usr/local/bin/elvishost; rm -rf /opt/elvishostcloud; systemctl daemon-reload
    echo "Désinstallé. Données gardées dans $DATA (supprimez /var/lib/elvishost pour tout effacer). Docker et Caddy restent installés." ;;
  *) echo "elvishost code | status | logs [n] | restart | update | version | uninstall" ;;
esac
EOF
chmod 755 /usr/local/bin/elvishost

step "Pare-feu…"
# Port(s) SSH réellement utilisés, pour ne jamais se couper l'accès au serveur
SSH_PORTS=$(sshd -T 2>/dev/null | awk '/^port /{print $2}'); [ -n "$SSH_PORTS" ] || SSH_PORTS=22
for p in $SSH_PORTS; do ufw allow "$p/tcp" >/dev/null; done
for p in 80 443 7443 7444 25 465 587 143 993 110 995 4190; do ufw allow "$p/tcp" >/dev/null; done
ufw allow 443/udp >/dev/null   # HTTP/3
if ! ufw status | grep -q "Status: active"; then ufw --force enable >/dev/null; fi

systemctl daemon-reload
systemctl enable "$SVC" elvishost-update.path >/dev/null 2>&1
systemctl restart elvishost-update.path >/dev/null 2>&1 || true
systemctl restart "$SVC"
echo "$V" > "$APP/resources/app-version"

step "Démarrage…"
for i in $(seq 1 60); do [ -s "$DATA/code-installation" ] || grep -q '"hash"' "$DATA/config.json" 2>/dev/null && break; sleep 1; done
IP=$(curl -fsS --max-time 6 https://1.1.1.1/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p' || true)
echo
echo "${G}✓ ElvisHostCloud $V est installé et démarré.${N}"
echo
if [ -s "$DATA/code-installation" ]; then
  echo "  1. Ouvrez ${B}https://${IP:-<adresse-du-serveur>}/${N} (certificat provisoire : acceptez l'avertissement du navigateur)"
  echo "  2. Code d'installation : ${B}$(cat "$DATA/code-installation")${N}"
  echo "  3. Choisissez le mot de passe, puis activez la double authentification (obligatoire)."
  echo "  4. Dans Accès web › HTTPS du serveur, indiquez votre nom de domaine pour un vrai certificat."
else
  echo "  Panneau : ${B}https://${IP:-<adresse-du-serveur>}/${N} (ou votre nom de domaine)"
fi
echo
echo "  Messagerie X3 : demandez à votre hébergeur d'ouvrir le port 25 sortant et de régler le reverse DNS (PTR) de ${IP:-cette adresse}."
echo "  Commandes : ${B}sudo elvishost code | status | logs | update${N}"
echo
