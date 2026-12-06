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
    local level="$1"
    local message="$2"
    local ts
    ts="$(TZ='Asia/Jakarta' date '+%Y-%m-%d %H:%M:%S WIB')"
    printf '[%s] [%s] %s\n' "${ts}" "${level}" "${message}" >> "${PIPELINE_LOG}"
    chmod 640 "${PIPELINE_LOG}" 2>/dev/null || true
}

exec 200>"${LOCK_FILE}"
if ! flock -n 200; then
    log_msg "WARN" "Pipeline masih berjalan (terkunci di ${LOCK_FILE}), siklus ini dilewati."
    exit 0
fi

START_EPOCH="$(date +%s)"
log_msg "INFO" "Memulai eksekusi pipeline Nusantara-WIB EnvPortal..."

if ! bash "${CHECK_NET_SCRIPT}"; then
    DURATION=$(( $(date +%s) - START_EPOCH ))
    log_msg "ERROR" "Gagal pada tahap check_network.sh (durasi: ${DURATION}s). Data lama dipertahankan."
    bash "${MONITOR_SCRIPT}" "FAILED_NETWORK" "${DURATION}"
    exit 1
fi

if ! bash "${INGEST_SCRIPT}"; then
    DURATION=$(( $(date +%s) - START_EPOCH ))
    log_msg "ERROR" "Gagal pada tahap ingest.sh (durasi: ${DURATION}s)."
    bash "${MONITOR_SCRIPT}" "FAILED_INGEST" "${DURATION}"
    exit 1
fi

if ! bash "${TRANSFORM_SCRIPT}"; then
    DURATION=$(( $(date +%s) - START_EPOCH ))
    log_msg "ERROR" "Gagal pada tahap transform.sh (durasi: ${DURATION}s)."
    bash "${MONITOR_SCRIPT}" "FAILED_TRANSFORM" "${DURATION}"
    exit 1
fi

DURATION=$(( $(date +%s) - START_EPOCH ))
bash "${MONITOR_SCRIPT}" "SUCCESS" "${DURATION}"
log_msg "INFO" "Pipeline data selesai dengan status SUCCESS dalam ${DURATION}s."

if [[ -x "${GENERATE_WEB_SCRIPT}" ]]; then
    if "${GENERATE_WEB_SCRIPT}"; then
        log_msg "INFO" "Portal web berhasil dirender ulang via generate_web.sh."
    else
        log_msg "WARN" "generate_web.sh mengembalikan exit code non-zero."
    fi
else
    log_msg "INFO" "Melewati render web: ${GENERATE_WEB_SCRIPT} belum ada atau belum executable."
fi
