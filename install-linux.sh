#!/bin/bash
# EkPanel — édition Serveur Linux (VPS Ubuntu 22.04 / 24.04, Debian 12 ; x86_64 et arm64).
#   curl -fsSL https://up.egs.ci/cloudhost/install.sh | sudo bash
# Installe : Docker Engine, Caddy (HTTPS automatique), EkPanel dans /opt/elvishostcloud, un compte de service
# « elvishost » (données dans /var/lib/elvishost), le service systemd « elvishostcloud » et la commande « elvishost ».
# Relancer le script met simplement à jour (les données sont gardées).
set -euo pipefail
# Deux sources : up.egs.ci (principale) et GitHub Releases (secours). La version la plus récente annoncée l'emporte, les
# autres servent de secours pour le téléchargement (ELVIS_BASE impose un seul serveur).
GH_RAW="https://raw.githubusercontent.com/elviskouame777/elvishostcloud-releases/main"
GH_DL="https://github.com/elviskouame777/elvishostcloud-releases/releases/latest/download"
UP="https://up.egs.ci/cloudhost"
SOURCES="${ELVIS_BASE:-$UP $GH_DL}"
APP=/opt/elvishostcloud
HOME_DIR=/var/lib/elvishost
DATA="$HOME_DIR/data"
SVC=elvishostcloud
USER_NAME=elvishost
B=$(printf '\033[1m'); G=$(printf '\033[32m'); R=$(printf '\033[31m'); Y=$(printf '\033[33m'); N=$(printf '\033[0m')
step() { echo "${B}→${N} $*"; }
die() { echo "${R}✗ $*${N}" >&2; exit 1; }

[ "$(uname -s)" = "Linux" ] || die "Ce script est pour un serveur Linux."
[ "$(id -u)" = 0 ] || die "Lancez-le en administrateur : curl -fsSL $UP/install.sh | sudo bash"
. /etc/os-release 2>/dev/null || true
case "${ID:-}:${ID_LIKE:-}" in ubuntu:*|debian:*|*:*debian*|*:*ubuntu*) ;; *) die "Système non pris en charge (${PRETTY_NAME:-inconnu}) : Ubuntu 22.04/24.04 ou Debian 12.";; esac
case "$(uname -m)" in x86_64|amd64) ARCH=x64 ;; aarch64|arm64) ARCH=arm64 ;; *) die "Processeur non pris en charge : $(uname -m)";; esac
command -v systemctl >/dev/null || die "systemd est nécessaire."

echo; echo "${B}EkPanel${N} — édition Serveur Linux"; echo
export DEBIAN_FRONTEND=noninteractive

step "Paquets du système…"
apt-get update -qq
# Bibliothèques d'Electron (noms « t64 » sur Ubuntu 24.04), outils d'archives, pare-feu
pkg() { for p in "$@"; do if apt-cache show "$p" >/dev/null 2>&1; then echo "$p"; return; fi; done; }
LIBS="$(pkg libasound2t64 libasound2) $(pkg libatk1.0-0t64 libatk1.0-0) $(pkg libatk-bridge2.0-0t64 libatk-bridge2.0-0) $(pkg libgtk-3-0t64 libgtk-3-0) $(pkg libcups2t64 libcups2)"
apt-get install -y -qq curl ca-certificates gnupg unzip zip tar ufw jq openssl fail2ban python3-systemd unattended-upgrades \
  libnss3 libgbm1 libxss1 libxshmfence1 libdrm2 libxkbcommon0 libxcomposite1 libxdamage1 libxrandr2 libpango-1.0-0 libsecret-1-0 $LIBS >/dev/null

# Mémoire d'appoint (swap) sur les petits serveurs : la construction des images Docker (X3, MySQL) peut manquer de mémoire
RAM_MB=$(awk '/^MemTotal:/{print int($2/1024)}' /proc/meminfo); SWAP_MB=$(awk '/^SwapTotal:/{print int($2/1024)}' /proc/meminfo)
if [ "$RAM_MB" -le 4096 ] && [ "$SWAP_MB" -eq 0 ] && [ ! -e /swapfile ] && [ "$(df -Pm / | awk 'NR==2{print $4}')" -gt 6144 ]; then
  step "Mémoire d'appoint de 2 Go (serveur de ${RAM_MB} Mo)…"
  if fallocate -l 2G /swapfile 2>/dev/null && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile; then
    grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  else rm -f /swapfile; echo "  (mémoire d'appoint impossible ici, on continue sans)"; fi
fi

step "Outils des sites (Git, 7-Zip, Redis, PostgreSQL, MySQL, bac à sable PHP)…"
# Redis et PostgreSQL du système : EkPanel lance ses propres instances (127.0.0.1, ses données) ; services par défaut coupés
EXTRA="git python3 bubblewrap xz-utils $(pkg 7zip p7zip-full) redis-server postgresql $(pkg libaio1t64 libaio1) libnuma1"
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
# Caddy garde la configuration envoyée par EkPanel (--resume) ; en attendant, une page d'attente
mkdir -p /etc/systemd/system/caddy.service.d
cat > /etc/systemd/system/caddy.service.d/elvishost.conf <<'EOF'
[Service]
ExecStart=
ExecStart=/usr/bin/caddy run --environ --resume --config /etc/caddy/Caddyfile
# API d'administration sur une socket du groupe caddy (le panneau en est membre ; les sites PHP ne la voient pas)
RuntimeDirectory=caddy
RuntimeDirectoryMode=0750
RuntimeDirectoryPreserve=yes
EOF
if ! grep -qE 'EkPanel|ElvisHostCloud' /etc/caddy/Caddyfile 2>/dev/null; then
  [ -f /etc/caddy/Caddyfile ] && cp /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.avant-elvishost-$(date +%s)"
  cat > /etc/caddy/Caddyfile <<'EOF'
# EkPanel : configuration de départ, remplacée par celle du panneau dès son démarrage.
{
  admin unix//run/caddy/admin.sock|0660
}
:80 {
  respond "EkPanel démarre…" 503
}
EOF
fi
systemctl daemon-reload; systemctl enable caddy >/dev/null 2>&1; systemctl restart caddy

step "Compte de service ${USER_NAME}…"
id "$USER_NAME" >/dev/null 2>&1 || useradd --system --home-dir "$HOME_DIR" --create-home --shell /usr/sbin/nologin "$USER_NAME"
usermod -aG docker "$USER_NAME"
usermod -aG caddy "$USER_NAME"   # API d'administration de Caddy (socket /run/caddy/admin.sock)
mkdir -p "$DATA"; chown -R "$USER_NAME:$USER_NAME" "$HOME_DIR"; chmod 750 "$HOME_DIR"

step "Téléchargement d'EkPanel…"
V=""; META=""; OKSRC=""
for S in $SOURCES; do
  M=$(curl -fsSL --connect-timeout 15 --max-time 60 "$S/latest-linux.json" 2>/dev/null) || { echo "${Y}Source injoignable : ${S%/releases/*}${N}"; continue; }
  SV=$(printf '%s' "$M" | jq -r '.version // empty' 2>/dev/null || true)
  [ -n "$SV" ] || continue
  if [ -z "$V" ] || [ "$(printf '%s\n%s\n' "$V" "$SV" | sort -V | tail -1)" != "$V" ]; then V="$SV"; META="$M"; OKSRC="$S"   # plus récente
  elif [ "$SV" = "$V" ]; then OKSRC="$OKSRC $S"; fi                                                                         # même version : secours
done
[ -n "$V" ] || die "Serveurs de mise à jour injoignables (up.egs.ci, GitHub)."
URL=$(printf '%s' "$META" | jq -r ".files.\"$ARCH\".url // empty")
SHA=$(printf '%s' "$META" | jq -r ".files.\"$ARCH\".sha256 // empty")
[ -n "$URL" ] && [ -n "$SHA" ] || die "Pas de version pour ce processeur ($ARCH)."
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
GOT=""
for S in $OKSRC; do
  if curl -fL --progress-bar "$S/$URL" -o "$TMP/app.tar.gz" && echo "$SHA  $TMP/app.tar.gz" | sha256sum -c --quiet - >/dev/null 2>&1; then GOT=1; break; fi
  echo "${Y}Téléchargement impossible ou fichier abîmé (${S%/releases/*}) : source suivante.${N}"
done
[ -n "$GOT" ] || die "Téléchargement impossible (ou fichier abîmé) : relancez la commande."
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
Description=EkPanel (édition Serveur)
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
Description=EkPanel : mise à jour demandée par le panneau
[Path]
PathExists=$DATA/maj-demandee
[Install]
WantedBy=multi-user.target
EOF
cat > /etc/systemd/system/elvishost-update.service <<EOF
[Unit]
Description=EkPanel : installation de la mise à jour
[Service]
Type=oneshot
ExecStartPre=/bin/rm -f $DATA/maj-demandee
ExecStart=/usr/local/bin/elvishost update
EOF

# Ports de la messagerie X3 : ouverts dans le pare-feu seulement quand X3 est installée. Le panneau (sans droits) dépose
# « ports-demande » (open ou close), systemd lance « elvishost mail-ports » en administrateur.
cat > /etc/systemd/system/elvishost-ports.path <<EOF
[Unit]
Description=EkPanel : ports de messagerie demandés par le panneau
[Path]
PathExists=$DATA/ports-demande
[Install]
WantedBy=multi-user.target
EOF
cat > /etc/systemd/system/elvishost-ports.service <<EOF
[Unit]
Description=EkPanel : ouverture ou fermeture des ports de messagerie
[Service]
Type=oneshot
ExecStart=/usr/local/bin/elvishost mail-ports
EOF

# Agent système : le panneau (sans droits) dépose « sys-demande », systemd lance l'agent en administrateur.
# Liste fermée de commandes (état, pare-feu, mises à jour, redémarrage, fail2ban, swap, CrowdSec) ; réponses dans /var/lib/elvishost-sys.
install -d -m 755 -o root -g root /usr/local/lib/elvishost /var/lib/elvishost-sys
cat > /usr/local/lib/elvishost/sysagent.py <<'PYEOF'
#!/usr/bin/env python3
# Agent système d'EkPanel (édition Serveur Linux), lancé en administrateur par systemd (elvishost-sys.path)
# quand le panneau, qui tourne sous le compte sans droits « elvishost », dépose une demande dans son dossier de données.
# Seules les commandes ci-dessous existent, chaque argument est vérifié. Les réponses sont écrites dans un dossier
# appartenant à root (le compte du panneau peut les lire, pas les remplacer ni y poser de lien symbolique).
import ipaddress, json, os, re, shutil, subprocess, sys, time

DATA = '/var/lib/elvishost/data'
OUT = '/var/lib/elvishost-sys'   # hors du dossier du compte elvishost (qui pourrait renommer un sous-dossier)
REQ = os.path.join(DATA, 'sys-demande')
PROTECTED = {'80/tcp', '443/tcp', '443/udp'}   # le panneau et les sites : jamais fermés depuis le panneau


def run(cmd, t=60):
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=t, env={**os.environ, 'LC_ALL': 'C', 'DEBIAN_FRONTEND': 'noninteractive'})
        return p.returncode, (p.stdout or '') + (p.stderr or '')
    except Exception as e:
        return 127, str(e)


def write(name, text):
    """Écriture sûre dans OUT : fichier neuf (O_EXCL, sans suivre de lien) puis renommage."""
    os.makedirs(OUT, mode=0o755, exist_ok=True)
    tmp = os.path.join(OUT, f'.{name}.{os.getpid()}')
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644)
    with os.fdopen(fd, 'w') as f:
        f.write(text)
    os.replace(tmp, os.path.join(OUT, name))


def read(path, n=200000):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
        with os.fdopen(fd) as f:
            return f.read(n)
    except OSError:
        return ''


def has(cmd):
    return shutil.which(cmd) is not None


def ssh_ports():
    rc, o = run(['sshd', '-T'])
    return sorted(set(re.findall(r'^port (\d+)$', o, re.M))) or ['22']


# ---------- état ----------
def st_ssh():
    rc, o = run(['sshd', '-T'])
    if rc != 0:
        return {'ok': False}
    cfg = {}
    for line in o.splitlines():
        k, _, v = line.partition(' ')
        cfg.setdefault(k, v)
    return {'ok': True, 'ports': ssh_ports(), 'password': cfg.get('passwordauthentication', ''), 'root': cfg.get('permitrootlogin', ''),
            'keys': cfg.get('pubkeyauthentication', '')}


def st_ufw():
    if not has('ufw'):
        return {'installed': False}
    rc, o = run(['ufw', 'status', 'numbered'])
    rules = []
    for m in re.finditer(r'^\[\s*(\d+)\]\s+(\S+(?: \(v6\))?)\s+(ALLOW|DENY|REJECT|LIMIT)(?: IN| OUT)?\s+(.+?)\s*$', o, re.M):
        to, v6 = m.group(2).replace(' (v6)', ''), '(v6)' in m.group(2) or '(v6)' in m.group(4)
        rules.append({'n': int(m.group(1)), 'to': to, 'action': m.group(3), 'from': m.group(4).replace(' (v6)', ''), 'v6': v6})
    return {'installed': True, 'active': 'Status: active' in o, 'rules': rules, 'ssh': ssh_ports()}


def st_listen():
    rc, o = run(['ss', '-H', '-ltnup'])
    out, seen = [], set()
    for line in o.splitlines():
        c = line.split()
        if len(c) < 5:
            continue
        proto, local = c[0], c[4]
        host, _, port = local.rpartition(':')
        if host.strip('[]') in ('127.0.0.1', '::1', '127.0.0.53', '127.0.0.54') or host.startswith('127.'):
            continue
        prog = (re.search(r'"([^"]+)"', line) or [None, ''])[1]
        k = (port, proto)
        if port.isdigit() and k not in seen:
            seen.add(k)
            out.append({'port': int(port), 'proto': proto, 'prog': prog})
    return sorted(out, key=lambda x: (x['port'], x['proto']))


def st_f2b():
    if not has('fail2ban-client'):
        return {'installed': False}
    rc, o = run(['fail2ban-client', 'status'], 20)
    if rc != 0:
        return {'installed': True, 'running': False}
    jails = [j.strip() for j in (re.search(r'Jail list:\s*(.*)', o) or [None, ''])[1].split(',') if j.strip()]
    out = []
    for j in jails:
        rc, s = run(['fail2ban-client', 'status', j], 20)
        g = lambda k: (re.search(k + r':\s*(.*)', s) or [None, ''])[1].strip()
        out.append({'name': j, 'banned': int(g('Currently banned') or 0), 'total': int(g('Total banned') or 0),
                    'failed': int(g('Currently failed') or 0), 'ips': g('Banned IP list').split()})
    return {'installed': True, 'running': True, 'jails': out}


def st_updates():
    rc, o = run(['apt-get', '-s', '-o', 'Debug::NoLocking=1', '--with-new-pkgs', 'upgrade'], 120)
    inst = [l for l in o.splitlines() if l.startswith('Inst ')]
    sec = [l for l in inst if '-security' in l]
    auto_conf = read('/etc/apt/apt.conf.d/20auto-upgrades')
    rc2, _ = run(['dpkg', '-s', 'unattended-upgrades'])
    auto = rc2 == 0 and re.search(r'Unattended-Upgrade\s+"1"', auto_conf) is not None
    job = {'state': read(os.path.join(OUT, 'apt-etat')).strip() or 'idle', 'log': read(os.path.join(OUT, 'apt.log'))[-4000:]}
    return {'pending': len(inst), 'security': len(sec), 'names': [l.split()[1] for l in inst][:60], 'auto': auto,
            'reboot': os.path.exists('/var/run/reboot-required'),
            'rebootPkgs': read('/var/run/reboot-required.pkgs').split()[:20], 'job': job}


def st_swap():
    mem = {k: int(v.split()[0]) for k, v in (l.split(':', 1) for l in read('/proc/meminfo').splitlines() if ':' in l)}
    return {'ramMb': mem.get('MemTotal', 0) // 1024, 'swapMb': mem.get('SwapTotal', 0) // 1024}


# ---------- CrowdSec : détection des attaques (journaux de Caddy et de SSH) + liste d'adresses malveillantes partagée ----------
CS_WL = '/etc/crowdsec/parsers/s02-enrich/elvishost-whitelist.yaml'


def cs_job():
    return {'state': read(os.path.join(OUT, 'cs-etat')).strip() or 'idle', 'log': read(os.path.join(OUT, 'cs.log'))[-4000:]}


def cs_allowed():
    return re.findall(r'^\s*-\s*"([0-9a-fA-F.:/]+)"', read(CS_WL), re.M)


def st_cs():
    if not has('cscli'):
        return {'installed': False, 'job': cs_job()}
    act = lambda u: run(['systemctl', 'is-active', u], 10)[1].strip() == 'active'
    out = {'installed': True, 'running': act('crowdsec'), 'bouncer': act('crowdsec-firewall-bouncer'), 'job': cs_job(),
           'caddyLog': os.path.exists('/etc/crowdsec/acquis.d/elvishost-caddy.yaml'), 'allowed': cs_allowed(), 'bans': [], 'alerts': [], 'community': 0}
    rc, o = run(['cscli', 'decisions', 'list', '-o', 'json'], 40)
    try:
        for a in json.loads(o or 'null') or []:
            for d in a.get('decisions') or []:
                if d.get('type') == 'ban':
                    out['bans'].append({'ip': d.get('value'), 'why': d.get('scenario') or a.get('scenario'), 'until': d.get('duration'), 'origin': d.get('origin'),
                                        'country': (a.get('source') or {}).get('cn', '')})
    except ValueError:
        pass
    out['bans'] = out['bans'][:200]
    rc, o = run(['cscli', 'decisions', 'list', '-a', '-o', 'raw'], 90)   # liste partagée (CAPI) et listes de blocage
    out['community'] = sum(1 for l in o.splitlines()[1:] if re.search(r',(CAPI|lists),', l))
    rc, o = run(['cscli', 'alerts', 'list', '-o', 'json', '-l', '15'], 40)
    try:
        for a in json.loads(o or 'null') or []:
            src = a.get('source') or {}
            out['alerts'].append({'ip': src.get('ip') or src.get('value'), 'why': a.get('scenario'), 'at': a.get('created_at') or a.get('start_at'),
                                  'country': src.get('cn', ''), 'as': src.get('as_name', ''), 'events': a.get('events_count', 0)})
    except ValueError:
        pass
    return out


def cs_write_allowed(ips):
    os.makedirs(os.path.dirname(CS_WL), exist_ok=True)
    body = ''.join(f'    - "{i}"\n' for i in ips) or '    - "127.0.0.1"\n'
    with open(CS_WL, 'w') as f:
        f.write('# Généré par EkPanel : adresses de l\'administrateur, jamais bannies par CrowdSec\n'
                'name: elvishost/whitelist\ndescription: "Administrateur EkPanel"\nwhitelist:\n  reason: "administrateur EkPanel"\n  ip:\n' + body)


def cs_ips(a):
    out = []
    for x in a:
        ip = str(ipaddress.ip_address(x))
        if ip not in out:
            out.append(ip)
    return out


def cs_install(a):
    if read(os.path.join(OUT, 'cs-etat')).strip() == 'running':
        raise ValueError('L\'installation de CrowdSec est déjà en cours.')
    ips = cs_ips(a[:8])
    cs_write_allowed(sorted(set(cs_allowed() + ips)))
    write('cs-etat', 'running\n')
    write('cs.log', '')
    log = os.path.join(OUT, 'cs.log')
    script = r"""set -e
export DEBIAN_FRONTEND=noninteractive
echo "== Dépôt officiel CrowdSec"
if ! dpkg -s crowdsec >/dev/null 2>&1; then
  curl -fsSL --retry 3 https://install.crowdsec.net | sh
  # Version officielle seulement (celle d'Ubuntu est ancienne) : dépôt injoignable → on s'arrête, rien n'est installé
  apt-cache policy crowdsec | grep -q packagecloud.io || { echo "Dépôt officiel CrowdSec injoignable (réseau ou DNS) : réessayez dans quelques minutes."; exit 1; }
  apt-get install -y -qq crowdsec
fi
echo "== API locale sur 127.0.0.1:8095 (le port 8080 est souvent pris par une application)"
sed -i -E 's#^(\s*listen_uri:).*#\1 127.0.0.1:8095#' /etc/crowdsec/config.yaml
sed -i -E 's#^url:.*#url: http://127.0.0.1:8095/#' /etc/crowdsec/local_api_credentials.yaml
echo "== Scénarios : sites (Caddy), failles web connues, SSH, système ; robots honnêtes (Google, Bing…) jamais bannis"
cscli hub update
cscli collections install crowdsecurity/caddy crowdsecurity/base-http-scenarios crowdsecurity/http-cve crowdsecurity/sshd crowdsecurity/linux crowdsecurity/whitelist-good-actors
echo "== Journal des accès de Caddy"
install -d -m 755 /var/log/caddy
id caddy >/dev/null 2>&1 && chown caddy:caddy /var/log/caddy
touch /var/log/caddy/access.log; id caddy >/dev/null 2>&1 && chown caddy:caddy /var/log/caddy/access.log
mkdir -p /etc/crowdsec/acquis.d
printf 'filenames:\n  - /var/log/caddy/access.log\nlabels:\n  type: caddy\n' > /etc/crowdsec/acquis.d/elvishost-caddy.yaml
systemctl enable crowdsec >/dev/null 2>&1 || true
systemctl restart crowdsec
echo "== Pare-feu CrowdSec (blocage réseau des adresses bannies)"
if command -v nft >/dev/null 2>&1; then B=crowdsec-firewall-bouncer-nftables; else B=crowdsec-firewall-bouncer-iptables; fi
dpkg -s "$B" >/dev/null 2>&1 || apt-get install -y -qq "$B"
F=/etc/crowdsec/bouncers/crowdsec-firewall-bouncer.yaml
sed -i -E 's#^api_url:.*#api_url: http://127.0.0.1:8095/#' "$F"
if ! grep -qE '^api_key: *[A-Za-z0-9]' "$F"; then K=$(cscli bouncers add "elvishost-fw-$(date +%s)" -o raw); sed -i -E "s#^api_key:.*#api_key: $K#" "$F"; fi
systemctl enable crowdsec-firewall-bouncer >/dev/null 2>&1 || true
systemctl restart crowdsec-firewall-bouncer
sleep 3; systemctl is-active --quiet crowdsec && systemctl is-active --quiet crowdsec-firewall-bouncer
echo "== CrowdSec est en place."
"""
    sh = os.path.join(OUT, 'cs-install.sh')
    with open(sh, 'w') as f:
        f.write(script)
    detach(f'bash {sh} >> {log} 2>&1; if [ $? = 0 ]; then echo done > {OUT}/cs-etat; else echo error > {OUT}/cs-etat; fi')
    return {'started': True}


def cs_unban(a):
    if len(a) != 1:
        raise ValueError('Adresse IP attendue.')
    ip = cs_ips(a)[0]
    if not has('cscli'):
        raise ValueError('CrowdSec n\'est pas installé.')
    rc, o = run(['cscli', 'decisions', 'delete', '--ip', ip], 30)
    if rc != 0:
        raise ValueError(o.strip()[:300])
    return {'ip': ip}


def cs_allow(a):
    if not a:
        raise ValueError('Adresse IP attendue.')
    ips = cs_ips(a[:8])
    allowed = sorted(set(cs_allowed() + ips))[-50:]
    cs_write_allowed(allowed)
    if has('cscli'):
        for ip in ips:
            run(['cscli', 'decisions', 'delete', '--ip', ip], 30)
        run(['systemctl', 'reload-or-restart', 'crowdsec'], 60)
    return {'ips': ips}


def cs_onoff(a):
    if len(a) != 1 or a[0] not in ('on', 'off'):
        raise ValueError('on ou off attendu.')
    if not has('cscli'):
        raise ValueError('CrowdSec n\'est pas installé.')
    verb = ['enable', '--now'] if a[0] == 'on' else ['disable', '--now']
    rc, o = run(['systemctl', *verb, 'crowdsec', 'crowdsec-firewall-bouncer'], 90)
    if rc != 0:
        raise ValueError(o.strip()[:300])
    return {'on': a[0] == 'on'}


def status(_):
    st = os.statvfs('/')
    return {'ssh': st_ssh(), 'ufw': st_ufw(), 'listen': st_listen(), 'f2b': st_f2b(), 'updates': st_updates(), 'swap': st_swap(), 'cs': st_cs(),
            'disk': {'total': st.f_blocks * st.f_frsize, 'free': st.f_bavail * st.f_frsize}, 'at': int(time.time())}


# ---------- actions ----------
def port_arg(a):
    if len(a) != 2 or not a[0].isdigit() or not 1 <= int(a[0]) <= 65535 or a[1] not in ('tcp', 'udp'):
        raise ValueError('Port attendu : un nombre de 1 à 65535, puis tcp ou udp.')
    return f'{int(a[0])}/{a[1]}'


def fw_open(a):
    p = port_arg(a)
    if not has('ufw'):
        raise ValueError('Le pare-feu ufw n\'est pas installé.')
    rc, o = run(['ufw', 'allow', p])
    if rc != 0:
        raise ValueError(o.strip()[:300])
    return {'port': p}


def fw_close(a):
    p = port_arg(a)
    if p in PROTECTED:
        raise ValueError(f'{p} sert au panneau et aux sites : il reste ouvert.')
    if p.split('/')[0] in ssh_ports() and p.endswith('/tcp'):
        raise ValueError(f'{p} est le port SSH de ce serveur : le fermer vous couperait l\'accès.')
    rc, o = run(['ufw', 'delete', 'allow', p])
    if rc != 0:
        raise ValueError(o.strip()[:300] or 'Règle introuvable.')
    return {'port': p}


def f2b_unban(a):
    if len(a) != 1:
        raise ValueError('Adresse IP attendue.')
    ip = str(ipaddress.ip_address(a[0]))
    rc, o = run(['fail2ban-client', 'unban', ip], 20)
    if rc != 0:
        raise ValueError(o.strip()[:300])
    return {'ip': ip}


def detach(script):
    """Tâche longue hors du service oneshot (systemd la tuerait à sa fin)."""
    if has('systemd-run') and os.path.isdir('/run/systemd/system'):
        run(['systemd-run', '--unit', f'elvishost-job-{int(time.time())}', '--no-block', '/bin/bash', '-c', script])
    else:
        subprocess.Popen(['/bin/bash', '-c', script], start_new_session=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def apt_upgrade(_):
    if read(os.path.join(OUT, 'apt-etat')).strip() == 'running':
        raise ValueError('Des mises à jour sont déjà en cours d\'installation.')
    write('apt-etat', 'running\n')
    write('apt.log', '')
    log = os.path.join(OUT, 'apt.log')
    opts = '-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold'
    detach(f'export DEBIAN_FRONTEND=noninteractive; {{ apt-get update && apt-get -y {opts} --with-new-pkgs upgrade && apt-get -y autoremove; }} >> {log} 2>&1; '
           f'if [ $? = 0 ]; then echo done > {OUT}/apt-etat; else echo error > {OUT}/apt-etat; fi')
    return {'started': True}


def reboot(_):
    if has('systemd-run') and os.path.isdir('/run/systemd/system'):
        rc, o = run(['systemd-run', '--on-active=5', '--unit', f'elvishost-reboot-{int(time.time())}', '/bin/systemctl', 'reboot'])
        if rc != 0:
            raise ValueError(o.strip()[:300])
        return {'in': 5}
    raise ValueError('Redémarrage impossible : systemd absent.')


def auto_updates(_):
    rc, o = run(['dpkg', '-s', 'unattended-upgrades'])
    if rc != 0:
        rc, o = run(['apt-get', 'install', '-y', '-qq', 'unattended-upgrades'], 600)
        if rc != 0:   # liste des paquets périmée ou réseau passager : on la recharge et on réessaie une fois
            run(['apt-get', 'update', '-qq'], 300)
            rc, o = run(['apt-get', 'install', '-y', '-qq', 'unattended-upgrades'], 600)
        if rc != 0:
            raise ValueError('Installation de unattended-upgrades impossible : ' + o.strip()[-300:])
    with open('/etc/apt/apt.conf.d/20auto-upgrades', 'w') as f:
        f.write('APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n')
    return {'auto': True}


def swap_create(_):
    s = st_swap()
    if s['swapMb'] > 0:
        raise ValueError('Ce serveur a déjà une mémoire d\'appoint.')
    if os.path.exists('/swapfile'):
        raise ValueError('/swapfile existe déjà : vérifiez-le à la main (swapon --show).')
    size = 2048 if s['ramMb'] <= 4096 else 4096
    if os.statvfs('/').f_bavail * os.statvfs('/').f_frsize < (size + 2048) * 1024 * 1024:
        raise ValueError(f'Pas assez d\'espace disque libre pour {size // 1024} Go de mémoire d\'appoint.')
    for cmd in (['fallocate', '-l', f'{size}M', '/swapfile'], ['chmod', '600', '/swapfile'], ['mkswap', '/swapfile'], ['swapon', '/swapfile']):
        rc, o = run(cmd, 300)
        if rc != 0:
            run(['swapoff', '/swapfile'])
            try:
                os.unlink('/swapfile')
            except OSError:
                pass
            raise ValueError(f'Mémoire d\'appoint impossible ({cmd[0]}) : {o.strip()[:300]}')
    fstab = read('/etc/fstab')
    if '/swapfile' not in fstab:
        with open('/etc/fstab', 'a') as f:
            f.write('/swapfile none swap sw 0 0\n')
    return {'swapMb': size}


CMDS = {'status': status, 'fw-open': fw_open, 'fw-close': fw_close, 'f2b-unban': f2b_unban, 'apt-upgrade': apt_upgrade,
        'reboot': reboot, 'auto-updates': auto_updates, 'swap-create': swap_create,
        'cs-install': cs_install, 'cs-unban': cs_unban, 'cs-allow': cs_allow, 'cs-onoff': cs_onoff}


def main():
    raw = read(REQ, 400)
    try:
        os.unlink(REQ)
    except OSError:
        pass
    parts = raw.split()
    if len(parts) < 2 or not re.fullmatch(r'[a-z0-9]{8,32}', parts[0]) or parts[1] not in CMDS or any(not re.fullmatch(r'[A-Za-z0-9.:/_-]{1,64}', a) for a in parts[2:]):
        write('resultat', json.dumps({'id': parts[0] if parts and re.fullmatch(r'[a-z0-9]{8,32}', parts[0]) else '', 'ok': False, 'error': 'Demande refusée.'}))
        return
    rid, cmd, args = parts[0], parts[1], parts[2:]
    try:
        res = {'id': rid, 'ok': True, 'data': CMDS[cmd](args)}
    except Exception as e:
        res = {'id': rid, 'ok': False, 'error': str(e)}
    write('resultat', json.dumps(res))


if __name__ == '__main__':
    if os.geteuid() != 0:
        sys.exit('Lancez : sudo elvishost sys')
    main()
PYEOF
chmod 755 /usr/local/lib/elvishost/sysagent.py
cat > /etc/systemd/system/elvishost-sys.path <<EOF
[Unit]
Description=EkPanel : demande d'administration du panneau
[Path]
PathExists=$DATA/sys-demande
[Install]
WantedBy=multi-user.target
EOF
cat > /etc/systemd/system/elvishost-sys.service <<EOF
[Unit]
Description=EkPanel : agent système
[Service]
Type=oneshot
ExecStart=/usr/bin/python3 /usr/local/lib/elvishost/sysagent.py
EOF

# Protection contre la force brute : fail2ban surveille SSH (journal systemd) ; un récidiviste est banni une semaine
SSHP=$(sshd -T 2>/dev/null | awk '/^port /{print $2}' | paste -sd, -); [ -n "$SSHP" ] || SSHP=22
mkdir -p /etc/fail2ban/jail.d
cat > /etc/fail2ban/jail.d/elvishost.conf <<EOF
# Généré par EkPanel
[DEFAULT]
bantime = 1h
findtime = 10m
maxretry = 5
[sshd]
enabled = true
port = $SSHP
backend = systemd
[recidive]
enabled = true
backend = auto
logpath = /var/log/fail2ban.log
bantime = 1w
findtime = 1d
EOF
systemctl enable fail2ban >/dev/null 2>&1 || true; systemctl restart fail2ban >/dev/null 2>&1 || true
# Mises à jour de sécurité automatiques (paquet unattended-upgrades)
[ -s /etc/apt/apt.conf.d/20auto-upgrades ] || printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > /etc/apt/apt.conf.d/20auto-upgrades

cat > /usr/local/bin/elvishost <<'EOF'
#!/bin/bash
# Commande d'administration d'EkPanel sur ce serveur (à lancer avec sudo)
set -euo pipefail
DATA=/var/lib/elvishost/data; SVC=elvishostcloud; GH_RAW="https://raw.githubusercontent.com/elviskouame777/elvishostcloud-releases/main"; UP="https://up.egs.ci/cloudhost"
CMD=$(basename "$0")   # ekpanel ou elvishost (ancien nom, gardé)
need_root() { [ "$(id -u)" = 0 ] || { echo "Lancez : sudo $CMD $*"; exit 1; }; }
ip() { curl -fsS --max-time 6 https://1.1.1.1/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p'; }
case "${1:-aide}" in
  code)    need_root code; if [ -s "$DATA/code-installation" ]; then echo "Code d'installation : $(cat "$DATA/code-installation")"; echo "Panneau : https://$(ip)/"; else echo "Le mot de passe du panneau est déjà choisi (pas de code d'installation)."; fi ;;
  status)  systemctl --no-pager status "$SVC" caddy docker | grep -E '●|Active:' ;;
  logs)    journalctl -u "$SVC" -n "${2:-100}" --no-pager -f ;;
  restart) need_root restart; systemctl restart "$SVC"; echo "EkPanel redémarré." ;;
  update)  need_root update; T=$(mktemp); trap 'rm -f "$T"' EXIT; if [ -n "${ELVIS_BASE:-}" ]; then curl -fsSL "$ELVIS_BASE/install.sh" -o "$T"; else { curl -fsSL --connect-timeout 15 "$UP/install.sh" -o "$T" && [ -s "$T" ]; } || curl -fsSL --connect-timeout 15 "$GH_RAW/install.sh" -o "$T"; fi; bash "$T" ;;
  mail-ports)   # 25 SMTP, 465/587 envoi, 143/993 IMAP, 4190 Sieve, 7443/7444 panneau X3 et webmail (par Caddy)
    need_root mail-ports; P="25 465 587 143 993 4190 7443 7444"
    W=$(head -c 10 "$DATA/ports-demande" 2>/dev/null | tr -cd 'a-z' || true); rm -f "$DATA/ports-demande"
    [ -n "$W" ] || W=$(tr -cd 'a-z' < /var/lib/elvishost-sys/ports-etat 2>/dev/null || true)
    [ -n "$W" ] || { [ -s "$DATA/x3-smtp/.env" ] && W=open || W=close; }
    case "$W" in
      open)  for p in $P; do ufw allow "$p/tcp" >/dev/null; done ;;
      close) for p in $P; do ufw delete allow "$p/tcp" >/dev/null 2>&1 || true; done ;;
      *) echo "Demande inconnue : $W"; exit 1 ;;
    esac
    for p in 110 995; do ufw delete allow "$p/tcp" >/dev/null 2>&1 || true; done   # POP3 : X3 ne l'utilise pas
    install -d -m 755 /var/lib/elvishost-sys; echo "$W" > /var/lib/elvishost-sys/ports-etat; chmod 644 /var/lib/elvishost-sys/ports-etat
    [ "$W" = open ] && echo "Ports de messagerie ouverts." || echo "Ports de messagerie fermés (messagerie X3 non installée)." ;;
  sys)     need_root sys; exec /usr/bin/python3 /usr/local/lib/elvishost/sysagent.py ;;
  version) cat /opt/elvishostcloud/resources/app-version 2>/dev/null || echo inconnue ;;
  uninstall)
    need_root uninstall
    read -r -p "Désinstaller EkPanel ? Les données de $DATA sont gardées. [o/N] " a; [ "$a" = o ] || exit 0
    systemctl disable --now "$SVC" elvishost-update.path elvishost-ports.path elvishost-sys.path 2>/dev/null || true; rm -f /usr/local/bin/ekpanel "/etc/systemd/system/$SVC.service" /etc/systemd/system/elvishost-update.* /etc/systemd/system/elvishost-ports.* /etc/systemd/system/elvishost-sys.* /usr/local/bin/elvishost; rm -rf /usr/local/lib/elvishost /var/lib/elvishost-sys /etc/fail2ban/jail.d/elvishost.conf; rm -rf /opt/elvishostcloud; systemctl daemon-reload
    echo "Désinstallé. Données gardées dans $DATA (supprimez /var/lib/elvishost pour tout effacer). Docker et Caddy restent installés." ;;
  *) echo "$CMD code | status | logs [n] | restart | update | version | mail-ports | uninstall" ;;
esac
EOF
chmod 755 /usr/local/bin/elvishost
ln -sf elvishost /usr/local/bin/ekpanel   # « sudo ekpanel … » : même commande, nom du panneau

step "Pare-feu…"
# Port(s) SSH réellement utilisés, pour ne jamais se couper l'accès au serveur
SSH_PORTS=$(sshd -T 2>/dev/null | awk '/^port /{print $2}'); [ -n "$SSH_PORTS" ] || SSH_PORTS=22
for p in $SSH_PORTS; do ufw allow "$p/tcp" >/dev/null; done
for p in 80 443; do ufw allow "$p/tcp" >/dev/null; done
ufw allow 443/udp >/dev/null   # HTTP/3
if ! ufw status | grep -q "Status: active"; then ufw --force enable >/dev/null; fi
/usr/local/bin/elvishost mail-ports >/dev/null   # messagerie X3 installée : ses ports restent ouverts ; sinon ils sont fermés

# Installation par un hébergeur (ex. ElvisHostCloud) : code d'installation fourni à l'avance (EKP_CODE=XXXXX-XXXXX)
# et nom de l'hébergeur (EKP_HEBERGEUR). Seulement à la toute première installation (aucune configuration existante).
if [ -n "${EKP_CODE:-}" ] && [ ! -s "$DATA/config.json" ]; then
  if printf '%s' "$EKP_CODE" | grep -Eq '^[A-Z0-9]{5}-[A-Z0-9]{5}$'; then
    HEB=$(printf '%s' "${EKP_HEBERGEUR:-}" | tr -cd 'A-Za-z0-9 .-' | cut -c1-40)
    printf '{"panel":{"enabled":false,"lan":false,"port":7800,"setupCode":"%s","hebergeur":"%s"}}\n' "$EKP_CODE" "$HEB" > "$DATA/config.json"
    chown "$USER_NAME:$USER_NAME" "$DATA/config.json"; chmod 600 "$DATA/config.json"
  else echo "${Y}EKP_CODE ignoré (format attendu : XXXXX-XXXXX).${N}"; fi
fi

systemctl daemon-reload
systemctl enable "$SVC" elvishost-update.path elvishost-ports.path elvishost-sys.path >/dev/null 2>&1
systemctl restart elvishost-update.path elvishost-ports.path elvishost-sys.path >/dev/null 2>&1 || true
systemctl restart "$SVC"
echo "$V" > "$APP/resources/app-version"

step "Démarrage…"
for i in $(seq 1 60); do [ -s "$DATA/code-installation" ] || grep -q '"hash"' "$DATA/config.json" 2>/dev/null && break; sleep 1; done
IP=$(curl -fsS --max-time 6 https://1.1.1.1/cdn-cgi/trace 2>/dev/null | sed -n 's/^ip=//p' || true)
echo
echo "${G}✓ EkPanel $V est installé et démarré.${N}"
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
echo "  Commandes : ${B}sudo ekpanel code | status | logs | update${N}"
echo
