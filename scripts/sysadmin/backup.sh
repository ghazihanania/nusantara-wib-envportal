#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C
export TZ="Asia/Jakarta"

BASE_DIR="/opt/nusantara-portal"
BACKUP_DIR="/var/backups/nusantara-portal"
LOG_FILE="/opt/nusantara-portal/logs/backup.log"

TIMESTAMP="$(date '+%Y-%m-%d_%H%M')"
ARCHIVE_NAME="backup_${TIMESTAMP}.tar.gz"
ARCHIVE_PATH="${BACKUP_DIR}/${ARCHIVE_NAME}"
CHECKSUM_FILE="${ARCHIVE_NAME}.sha256"

log_msg() {
    local level="$1"
    local message="$2"
    mkdir -p "$(dirname "${LOG_FILE}")"
    printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S WIB')" "${level}" "${message}" >> "${LOG_FILE}"
}

mkdir -p "${BACKUP_DIR}"

# Pastikan folder target di /opt/nusantara-portal tersedia
for sub in data scripts web config; do
    if [[ ! -d "${BASE_DIR}/${sub}" ]]; then
        log_msg "ERROR" "Direktori sumber tidak ditemukan: ${BASE_DIR}/${sub}"
        exit 1
    fi
done

# 1. Buat arsip terkompresi (mengecualikan logs/ agar tidak error saat file log sedang ditulis)
tar -czf "${ARCHIVE_PATH}" -C "${BASE_DIR}" data scripts web config

# 2. Buat checksum SHA-256 portabel (relatif di dalam folder backup)
(
    cd "${BACKUP_DIR}"
    sha256sum "${ARCHIVE_NAME}" > "${CHECKSUM_FILE}"
)

# 3. Kunci izin file backup & checksum menjadi 640
chmod 640 "${ARCHIVE_PATH}" "${BACKUP_DIR}/${CHECKSUM_FILE}"

ARCHIVE_SIZE="$(du -h "${ARCHIVE_PATH}" | awk '{print $1}')"
log_msg "SUCCESS" "Backup berhasil dibuat: ${ARCHIVE_NAME} (${ARCHIVE_SIZE}) + ${CHECKSUM_FILE}"

# 4. Rotasi A: Hapus arsip & checksum yang berusia lebih dari 7 hari
DELETED_OLD=0
while IFS= read -r old_file; do
    rm -f "${old_file}" "${old_file}.sha256"
    DELETED_OLD=$((DELETED_OLD + 1))
done < <(find "${BACKUP_DIR}" -maxdepth 1 -type f -name 'backup_*.tar.gz' -mtime +7)

if [[ ${DELETED_OLD} -gt 0 ]]; then
    log_msg "ROTATE" "Menghapus ${DELETED_OLD} arsip backup berusia > 7 hari."
fi

# 5. Rotasi B: Pertahankan maksimal 10 arsip terbaru
DELETED_EXCESS=0
mapfile -t ALL_BACKUPS < <(ls -1t "${BACKUP_DIR}"/backup_*.tar.gz 2>/dev/null || true)
if [[ ${#ALL_BACKUPS[@]} -gt 10 ]]; then
    for ((i=10; i<${#ALL_BACKUPS[@]}; i++)); do
        rm -f "${ALL_BACKUPS[$i]}" "${ALL_BACKUPS[$i]}.sha256"
        DELETED_EXCESS=$((DELETED_EXCESS + 1))
    done
fi

if [[ ${DELETED_EXCESS} -gt 0 ]]; then
    log_msg "ROTATE" "Menghapus ${DELETED_EXCESS} arsip backup berlebih (batas maksimal 10 arsip)."
fi
