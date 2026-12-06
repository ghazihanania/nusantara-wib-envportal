#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C

BASE_DIR="/opt/nusantara-portal"
LOG_DIR="${BASE_DIR}/logs"
PIPELINE_LOG="${LOG_DIR}/pipeline.log"
LOCK_FILE="${LOG_DIR}/pipeline.lock"

CHECK_NET_SCRIPT="${BASE_DIR}/scripts/pipeline/check_network.sh"
INGEST_SCRIPT="${BASE_DIR}/scripts/pipeline/ingest.sh"
TRANSFORM_SCRIPT="${BASE_DIR}/scripts/pipeline/transform.sh"
MONITOR_SCRIPT="${BASE_DIR}/scripts/devops/monitor_resource.sh"
GENERATE_WEB_SCRIPT="${BASE_DIR}/web/generate_web.sh"

mkdir -p "${LOG_DIR}"
log_msg() {
    local ts
    ts="$(TZ='Asia/Jakarta' date '+%Y-%m-%d %H:%M:%S WIB')"
    printf '[%s] [%s] %s\n' "${ts}" "$1" "$2" >> "${PIPELINE_LOG}"
    chmod 640 "${PIPELINE_LOG}" 2>/dev/null || true
}
exec 200>"${LOCK_FILE}"
if ! flock -n 200; then
    log_msg "WARN" "Pipeline masih berjalan (terkunci di ${LOCK_FILE}), siklus ini dilewati."
    exit 0
fi

START_EPOCH="$(date +%s)"
log_msg "INFO" "Memulai eksekusi pipeline Nusantara-WIB EnvPortal..."

for step in "check_network.sh:FAILED_NETWORK" "ingest.sh:FAILED_INGEST" "transform.sh:FAILED_TRANSFORM"; do
    script_name="${step%%:*}"
    fail_status="${step##*:}"
    if ! bash "${BASE_DIR}/scripts/pipeline/${script_name}"; then
        DURATION=$(( $(date +%s) - START_EPOCH ))
        log_msg "ERROR" "Gagal pada tahap ${script_name} (durasi: ${DURATION}s)."
        bash "${MONITOR_SCRIPT}" "${fail_status}" "${DURATION}"
        exit 1
    fi
done

DURATION=$(( $(date +%s) - START_EPOCH ))
bash "${MONITOR_SCRIPT}" "SUCCESS" "${DURATION}"
log_msg "INFO" "Pipeline data selesai dengan status SUCCESS dalam ${DURATION}s."

if [[ -x "${GENERATE_WEB_SCRIPT}" ]]; then
    "${GENERATE_WEB_SCRIPT}" && log_msg "INFO" "Portal web berhasil dirender ulang." || log_msg "WARN" "generate_web.sh gagal."
else
    log_msg "INFO" "Melewati render web: ${GENERATE_WEB_SCRIPT} belum ada atau belum executable."
fi
