# ElvisHostCloud — releases

Installation de l'édition **Serveur Linux** (Ubuntu 22.04 / 24.04, Debian 12 — x86_64 et arm64) :

```bash
curl -fsSL https://raw.githubusercontent.com/elviskouame777/elvishostcloud-releases/main/install.sh | sudo bash
```

Serveur de secours :

```bash
curl -fsSL https://maj.evostudio.fr/cloudhost/install.sh | sudo bash
```

Les archives Linux et `latest-linux.json` (version + empreintes SHA-256) sont dans les [Releases](https://github.com/elviskouame777/elvishostcloud-releases/releases/latest).
Après l'installation : `sudo elvishost code | status | logs | update`.
