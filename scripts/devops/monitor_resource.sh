#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C

STATUS="${1:-SUCCESS}"
DURATION_SEC="${2:-0}"

BASE_DIR="/opt/nusantara-portal"
LOG_DIR="${BASE_DIR}/logs"
BACKUP_DIR="/var/backups/nusantara-portal"

RESOURCE_LOG="${LOG_DIR}/resource.log"
RESOURCE_ENV="${LOG_DIR}/resource_latest.env"
TMP_ENV="${RESOURCE_ENV}.tmp.$$"

mkdir -p "${LOG_DIR}"

LAST_RUN_TIME="$(TZ='Asia/Jakarta' date '+%Y-%m-%d %H:%M:%S WIB')"

CPU_USAGE_PCT="$(top -bn1 | awk -F',' '/%Cpu/ {
    for (i = 1; i <= NF; i++) {
        if ($i ~ /id/) {
            gsub(/[^0-9.]/, "", $i)
            printf "%.1f", 100 - $i
            exit
        }
    }
}')"
CPU_USAGE_PCT="${CPU_USAGE_PCT:-0.0}"

read -r RAM_TOTAL_MB RAM_USED_MB RAM_USAGE_PCT < <(free -m | awk '/^Mem:/ {
    total = $2
    used = $3
    pct = (total > 0) ? (used / total) * 100 : 0
    printf "%d %d %.1f", total, used, pct
}')

DISK_USAGE_PCT="$(df -P / | awk 'NR==2 {gsub(/%/, "", $5); print $5}')"
DISK_USAGE_PCT="${DISK_USAGE_PCT:-0}"

LAST_BACKUP_FILE="Belum ada"
if [[ -d "${BACKUP_DIR}" ]]; then
    LATEST_PATH="$(ls -1t "${BACKUP_DIR}"/backup_*.tar.gz 2>/dev/null | head -n 1 || true)"
    if [[ -n "${LATEST_PATH}" ]]; then
        LAST_BACKUP_FILE="$(basename "${LATEST_PATH}")"
    fi
fi

printf '[%s] STATUS=%s DURATION=%ss CPU=%s%% RAM=%s/%sMB (%s%%) DISK=%s%% BACKUP=%s\n' \
    "${LAST_RUN_TIME}" "${STATUS}" "${DURATION_SEC}" "${CPU_USAGE_PCT}" \
    "${RAM_USED_MB}" "${RAM_TOTAL_MB}" "${RAM_USAGE_PCT}" "${DISK_USAGE_PCT}" \
    "${LAST_BACKUP_FILE}" >> "${RESOURCE_LOG}"
chmod 640 "${RESOURCE_LOG}"

cat <<ENV_EOF > "${TMP_ENV}"
LAST_RUN_TIME="${LAST_RUN_TIME}"
PIPELINE_STATUS="${STATUS}"
PIPELINE_DURATION_SEC="${DURATION_SEC}"
CPU_USAGE_PCT="${CPU_USAGE_PCT}"
RAM_USED_MB="${RAM_USED_MB}"
RAM_TOTAL_MB="${RAM_TOTAL_MB}"
RAM_USAGE_PCT="${RAM_USAGE_PCT}"
DISK_USAGE_PCT="${DISK_USAGE_PCT}"
LAST_BACKUP_FILE="${LAST_BACKUP_FILE}"
ENV_EOF

chmod 640 "${TMP_ENV}"
mv -f "${TMP_ENV}" "${RESOURCE_ENV}"
