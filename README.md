# 🚀 Bash Scripts Collection
Bash scripts for sysadmin, homelab and DevOps automation

![GitHub stars](https://img.shields.io/github/stars/kjedynak00/bash-scripts?style=social)
![Last commit](https://img.shields.io/github/last-commit/kjedynak00/bash-scripts)
![Repo size](https://img.shields.io/github/repo-size/kjedynak00/bash-scripts)
![Top language](https://img.shields.io/github/languages/top/kjedynak00/bash-scripts)
![Bash Scripts](https://img.shields.io/badge/Bash-Scripts-green)
![Linux Compatible](https://img.shields.io/badge/Linux-Compatible-blue)
![Automation](https://img.shields.io/badge/Automation-Ready-success)
![Maintained](https://img.shields.io/badge/Maintained-Yes-brightgreen)

---
## 📊 Quick Stats

Category | Script | Description | Status |
| :--- | :--- | :--- | :--- |
| **Monitoring** | [`server-monitoring.sh`](server-monitoring.sh) | 🖥️ Disk / CPU / RAM / load / network / pending updates + Discord alerts | 🟢 Production |
| **Monitoring** | [`ping-logger.sh`](ping-logger.sh) | 🌐 Internet watchdog (8.8.8.8) – logs only DOWN/UP transitions | 🟢 Production |
| **Monitoring** | [`homelab-daily-raport.sh`](homelab-daily-raport.sh) | 📊 Daily Kubernetes health report: nodes, pods, ArgoCD, Longhorn and backups → Discord | 🟢 Production |
| **Automation** | [`auto-update.sh`](auto-update.sh) | 🔄 apt updates with a pre-check, log file and Discord summary | 🟢 Production |
| **Utilities** | [`random-number-generator.sh`](random-number-generator.sh) | 🎲 Writes rows of random numbers from `/dev/urandom` to `file.txt` | 🟢 Production |

---
## 🧰 Scripts

### 🖥️ server-monitoring.sh
One-shot health check, meant to run from cron. Sends a Discord message when a threshold is exceeded:

Check | Alert when |
| :--- | :--- |
| Disk usage (`/`, `/boot`) | > 60% |
| CPU usage | > 70% |
| RAM usage | > 70% |
| Pending apt updates | at least one |

Also reports uptime, load average and RX/TX traffic of the active network interface.

**Configuration:** `WEBHOOK_URL`, monitored partitions in `PARTITION=(...)`, thresholds inside the script.

### 🌐 ping-logger.sh
Pings `8.8.8.8` in an endless loop and writes a line only when the connection goes down (🌐 INTERNET DOWN) or comes back (✅ INTERNET BACK UP). The last state is kept in a state file, so a restart does not log a false change.

**Configuration:** `LOGFILE`, `STATEFILE` (default: a USB drive under `/mnt/usb-drv/1tb/`).  
Run it in the background, e.g. as a systemd service or with `nohup ./ping-logger.sh &`.

### 📊 homelab-daily-raport.sh
Daily health report of the Kubernetes cluster posted to Discord – one message with ✅ All good or ⚠️ number of issues:

Section | Checks | ⚠️ when |
| :--- | :--- | :--- |
| **Nodes** | Ready status, root disk size and free space (kubelet API, no extra pods) | NotReady, below 20% free or no data |
| **Pods** | every pod in the cluster | not running, not ready or restarted in the last 24h |
| **ArgoCD** | sync and health of every app | not `Synced` / `Healthy` |
| **Backups & jobs** | last result of every CronJob (Longhorn recurring jobs too), Longhorn volumes and their backups | job failed, volume degraded, no backup in the last 26h |

The ArgoCD and Longhorn sections are skipped automatically when they are not installed. Runs on its own from any machine with `kubectl` access to the cluster.

**Configuration:** `WEBHOOK_URL`, `DISK_MIN_FREE`, `BACKUP_MAX_AGE_H` and namespaces at the top of the script.  
Test without sending anything:
```bash
./homelab-daily-raport.sh --dry-run
```

### 🔄 auto-update.sh
Checks for available packages first and only then runs `apt-get` upgrades.
- logs every run with the hostname to `LOGFILE`
- sends a Discord summary with the list of updated packages
- reports whether a reboot is required (`/var/run/reboot-required`)
- stops with an error message when `apt` or `curl` fails

**Configuration:** `WEBHOOK_URL`, `LOGFILE` (default: `/mnt/NAS/home-lab/logs/updates.txt`). Run as root.

### 🎲 random-number-generator.sh
Appends 20 rows to `file.txt`, each with 1–7 random 32-bit numbers read from `/dev/urandom` (unlike Bash `$RANDOM`, suitable where unpredictability matters).

**Configuration:** `OUTFILE`, `ROWS`, `MAX_PER_ROW` at the top of the script.

---
## 🔧 Configuration
No real secrets are stored in this repository. Before running a script, replace the placeholders at the top of the file:
```bash
WEBHOOK_URL="EXAMPLE_WEBHOOK_URL"  # your Discord webhook URL
```
Keep webhook URLs out of Git – anyone with the URL can post to your channel.

---
## ⚙️ Requirements
- Linux (Debian / Ubuntu for `auto-update.sh` and the updates check)
- Bash 4+
- `curl` – Discord notifications
- `jq` – used by `auto-update.sh` (has a fallback without it)
- `bc` – CPU / RAM checks in `server-monitoring.sh`
- `kubectl` – `homelab-daily-raport.sh` (with `jq` or `python3` for JSON)

---
## ▶️ Usage
```bash
chmod +x script-name.sh
./script-name.sh
```
Example cron entries (`crontab -e`):
```bash
*/15 * * * * /path/to/server-monitoring.sh
0 8 * * *    /path/to/homelab-daily-raport.sh
0 4 * * 0    /path/to/auto-update.sh
```

---
## 👋 Contact
- Author: Kacper Jedynak
- Homelab: [kjedynak00/Home-lab](https://github.com/kjedynak00/Home-lab)
