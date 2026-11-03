#!/bin/bash
# Version 0.1 Added message and dates etc.
# Version 0.2 Added disk usage and uptime for each node
# Version 0.3 Added warning for nodes with less than 20% free disk space
# Version 1.0 Rewritten as a cluster health report: node status and disk from the kubelet API (no privileged pods),
#             pods not ready / restarted, ArgoCD apps, Longhorn volumes and backups, CronJob results.
#             --dry-run prints the report instead of sending it
# Version 1.1 Works from cron / sudo on k3s (uses /etc/rancher/k3s/k3s.yaml when KUBECONFIG is not set), shows the kubectl error

WEBHOOK_URL="EXAMPLE_WEBHOOK_URL"  # Replace with your actual Discord webhook URL
DISK_MIN_FREE=20                   # warn below this % of free disk space
BACKUP_MAX_AGE_H=26                # warn when the last Longhorn backup of a volume is older
LONGHORN_NS="longhorn-system"
ARGOCD_NS="argocd"

DRY_RUN="no"
[ "$1" = "--dry-run" ] && DRY_RUN="yes"

DATE=$(date +"%Y-%m-%d %H:%M")
SINCE_24H=$(date -u -d '24 hours ago' +%FT%TZ)
SINCE_BACKUP=$(date -u -d "$BACKUP_MAX_AGE_H hours ago" +%FT%TZ)
ISSUES=0
BODY=""

have() { command -v "$1" >/dev/null 2>&1; }

add() { BODY+=$'\n'"$1"; }

warn() {
  ISSUES=$((ISSUES + 1))
  add "• ⚠️ $1"
}

# ISO time (UTC) -> local "MM-DD HH:MM"
local_time() { date -d "$1" +"%m-%d %H:%M" 2>/dev/null || echo "$1"; }

# prints "<capacity bytes> <available bytes>" of the node root filesystem
node_fs() {
  local raw
  raw=$(kubectl get --raw "/api/v1/nodes/$1/proxy/stats/summary" 2>/dev/null) || return
  if have jq; then
    jq -r '.node.fs | "\(.capacityBytes) \(.availableBytes)"' <<< "$raw"
  else
    python3 -c 'import json,sys; f=json.load(sys.stdin)["node"]["fs"]; print(f["capacityBytes"], f["availableBytes"])' <<< "$raw"
  fi
}

# cron and sudo start with a minimal environment - on k3s use its kubeconfig and built-in kubectl
PATH="$PATH:/usr/local/bin:/snap/bin"
[ -z "$KUBECONFIG" ] && [ -r /etc/rancher/k3s/k3s.yaml ] && export KUBECONFIG=/etc/rancher/k3s/k3s.yaml
if ! have kubectl && have k3s; then
  kubectl() { k3s kubectl "$@"; }
fi
if ! have kubectl && ! have k3s; then
  echo "Error: kubectl is not installed" >&2
  exit 1
fi
if ! KUBE_ERROR=$(kubectl get nodes 2>&1 >/dev/null); then
  echo "Error: cluster is not reachable: ${KUBE_ERROR:0:200}" >&2
  exit 1
fi

# Nodes - Ready condition and root disk space
add ""
add "**:file_cabinet: Nodes:**"
while read -r node ready; do
  read -r cap avail <<< "$(node_fs "$node")"
  if [ -z "$cap" ] || [ "$cap" -eq 0 ]; then
    disk="❓ no disk data"
    disk_ok="no"
  else
    free=$((avail * 100 / cap))
    disk="$((cap / 1024 / 1024 / 1024)) GB, ${free}% free"
    disk_ok="yes"
    [ "$free" -lt "$DISK_MIN_FREE" ] && disk_ok="no"
  fi
  status="Ready"
  [ "$ready" != "True" ] && status="NotReady"
  line="**$node**: $status, $disk"
  if [ "$ready" = "True" ] && [ "$disk_ok" = "yes" ]; then
    add "• $line"
  else
    warn "$line"
  fi
done < <(kubectl get nodes -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}')

# Pods - not running, not ready or restarted in the last 24h ("|" as separator, so empty fields are kept)
add ""
add "**:package: Pods:**"
POD_ISSUES=0
while IFS='|' read -r pod phase ready finished; do
  [ -z "$pod" ] && continue
  problem=""
  case "$phase" in
    Succeeded) continue ;;
    Running) [[ " $ready " == *" false "* ]] && problem="not ready" ;;
    *) problem="$phase" ;;
  esac
  if [ -z "$problem" ]; then
    for t in $finished; do
      [[ "$t" > "$SINCE_24H" ]] && problem="restarted in the last 24h" && break
    done
  fi
  if [ -n "$problem" ]; then
    warn "\`$pod\` – $problem"
    POD_ISSUES=$((POD_ISSUES + 1))
  fi
done < <(kubectl get pods -A -o jsonpath='{range .items[*]}{.metadata.namespace}/{.metadata.name}{"|"}{.status.phase}{"|"}{.status.containerStatuses[*].ready}{"|"}{.status.containerStatuses[*].lastState.terminated.finishedAt}{"\n"}{end}')
[ "$POD_ISSUES" -eq 0 ] && add "• All pods running"

# ArgoCD - apps that are not Synced / Healthy
APPS=$(kubectl -n "$ARGOCD_NS" get applications -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.sync.status}{" "}{.status.health.status}{"\n"}{end}' 2>/dev/null)
if [ -n "$APPS" ]; then
  add ""
  add "**:octopus: ArgoCD:**"
  APP_COUNT=0
  APP_ISSUES=0
  while read -r app sync health; do
    [ -z "$app" ] && continue
    APP_COUNT=$((APP_COUNT + 1))
    if [ "$sync" != "Synced" ] || [ "$health" != "Healthy" ]; then
      warn "\`$app\` – $sync / $health"
      APP_ISSUES=$((APP_ISSUES + 1))
    fi
  done <<< "$APPS"
  [ "$APP_ISSUES" -eq 0 ] && add "• All $APP_COUNT apps Synced / Healthy"
fi

# Backups - result of every CronJob (Longhorn recurring jobs are CronJobs too) and the age of Longhorn backups
add ""
add "**:floppy_disk: Backups & jobs:**"
while read -r job suspend last_schedule last_success active; do
  [ -z "$job" ] && continue
  [ "$suspend" = "true" ] && continue
  if [ "$last_success" = "-" ]; then
    [ "$last_schedule" = "-" ] && add "• \`$job\` – not run yet" || warn "\`$job\` – never succeeded"
  elif [[ "$last_schedule" > "$last_success" ]] && [ "$active" = "-" ]; then
    warn "\`$job\` – last run failed (last success $(local_time "$last_success"))"
  else
    add "• \`$job\` – last success $(local_time "$last_success")"
  fi
done < <(kubectl get cronjobs -A -o go-template='{{range .items}}{{.metadata.namespace}}/{{.metadata.name}} {{or .spec.suspend false}} {{or .status.lastScheduleTime "-"}} {{or .status.lastSuccessfulTime "-"}} {{if .status.active}}yes{{else}}-{{end}}{{"\n"}}{{end}}' 2>/dev/null)

if VOLUMES=$(kubectl -n "$LONGHORN_NS" get volumes.longhorn.io -o jsonpath='{range .items[*]}{.metadata.name}{" "}{.status.kubernetesStatus.pvcName}{" "}{.status.state}{" "}{.status.robustness}{"\n"}{end}' 2>/dev/null); then
  # newest completed backup of every volume: "<volume> <time>"
  LAST_BACKUPS=$(kubectl -n "$LONGHORN_NS" get backups.longhorn.io -o jsonpath='{range .items[*]}{.status.volumeName}{" "}{.status.state}{" "}{.status.backupCreatedAt}{"\n"}{end}' 2>/dev/null \
    | awk '$2 == "Completed" && $3 > last[$1] { last[$1] = $3 } END { for (v in last) print v, last[v] }')
  VOL_COUNT=0
  VOL_OK=0
  while read -r vol pvc state robustness; do
    [ -z "$vol" ] && continue
    VOL_COUNT=$((VOL_COUNT + 1))
    name="${pvc:-$vol}"
    if [ "$state" = "attached" ] && [ "$robustness" != "healthy" ]; then
      warn "volume \`$name\` is $robustness"
    fi
    last=$(awk -v v="$vol" '$1 == v { print $2 }' <<< "$LAST_BACKUPS")
    if [ -z "$last" ]; then
      warn "volume \`$name\` has no backup"
    elif [[ "$last" < "$SINCE_BACKUP" ]]; then
      warn "volume \`$name\` – last backup $(local_time "$last")"
    else
      VOL_OK=$((VOL_OK + 1))
    fi
  done <<< "$VOLUMES"
  add "• Longhorn: $VOL_OK/$VOL_COUNT volumes backed up in the last ${BACKUP_MAX_AGE_H}h"
fi

if [ "$ISSUES" -eq 0 ]; then
  SUMMARY="✅ All good"
else
  SUMMARY="⚠️ $ISSUES issue(s)"
fi
REPORT=":computer: **Daily Homelab Report — $DATE**"$'\n'"$SUMMARY$BODY"

# Discord rejects messages longer than 2000 characters
if [ "${#REPORT}" -gt 1990 ]; then
  REPORT="${REPORT:0:1980}"$'\n…'
fi

if [ "$DRY_RUN" = "yes" ]; then
  echo "$REPORT"
  exit 0
fi

if [ "$WEBHOOK_URL" = "EXAMPLE_WEBHOOK_URL" ] || [ -z "$WEBHOOK_URL" ]; then
  echo "Error: set WEBHOOK_URL at the top of the script, or run with --dry-run" >&2
  exit 1
fi

if have jq; then
  PAYLOAD=$(jq -n --arg content "$REPORT" '{content: $content}')
else
  PAYLOAD=$(python3 -c 'import json,sys; print(json.dumps({"content": sys.stdin.read()}))' <<< "$REPORT")
fi

if ! curl -fsS -X POST -H "Content-Type: application/json" --data "$PAYLOAD" "$WEBHOOK_URL" >/dev/null; then
  echo "Error: failed to send the report to Discord" >&2
  exit 1
fi
