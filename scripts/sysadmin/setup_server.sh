#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C

# Pastikan script dijalankan sebagai root / sudo
if [[ "${EUID}" -ne 0 ]]; then
    echo "[ERROR] Script ini wajib dijalankan dengan sudo: sudo bash $0 \"\$USER\"" >&2
    exit 1
fi

TARGET_USER="${1:-${SUDO_USER:-$USER}}"
if ! id "${TARGET_USER}" &>/dev/null; then
    echo "[ERROR] User '${TARGET_USER}' tidak ditemukan di sistem." >&2
    exit 1
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_APACHE_CONF="${SCRIPT_DIR}/../../config/apache/nusantara-portal.conf"

if [[ ! -f "${REPO_APACHE_CONF}" ]]; then
    echo "[ERROR] File konfigurasi tidak ditemukan di: ${REPO_APACHE_CONF}" >&2
    exit 1
fi

echo "=== [1/6] Memeriksa dan menginstall paket wajib ==="
PACKAGES=(apache2 curl jq git cron rsync tree)
MISSING_PKGS=()
for pkg in "${PACKAGES[@]}"; do
    if ! dpkg -s "${pkg}" &>/dev/null; then
        MISSING_PKGS+=("${pkg}")
    fi
done

if [[ ${#MISSING_PKGS[@]} -gt 0 ]]; then
    apt-get update -qq
    apt-get install -y "${MISSING_PKGS[@]}"
else
    echo "Semua paket wajib sudah terinstall."
fi

systemctl enable --now apache2
systemctl enable --now cron

echo "=== [2/6] Mengatur grup 'datateam' dan hak akses log Apache ('adm') ==="
if ! getent group datateam >/dev/null; then
    groupadd datateam
    echo "Grup 'datateam' berhasil dibuat."
fi

usermod -aG datateam,adm "${TARGET_USER}"
echo "User '${TARGET_USER}' ditambahkan ke grup 'datateam' dan 'adm'."

echo "=== [3/6] Membuat seluruh struktur direktori baku (Bagian 6B) ==="
mkdir -p \
    /opt/nusantara-portal/scripts/pipeline \
    /opt/nusantara-portal/scripts/sysadmin \
    /opt/nusantara-portal/scripts/devops \
    /opt/nusantara-portal/web \
    /opt/nusantara-portal/config/apache \
    /opt/nusantara-portal/config/cron \
    /opt/nusantara-portal/data/raw \
    /opt/nusantara-portal/data/processed \
    /opt/nusantara-portal/data/summary \
    /opt/nusantara-portal/logs \
    /var/www/nusantara-portal/downloads \
    /var/backups/nusantara-portal \
    /srv/git

echo "=== [4/6] Mengatur kepemilikan dan permission ketat (Anti Permission Denied) ==="
chown -R "${TARGET_USER}:datateam" \
    /opt/nusantara-portal \
    /var/www/nusantara-portal \
    /var/backups/nusantara-portal \
    /srv/git

# SetGID (2775) pada folder kerja kolaboratif agar file baru otomatis mewarisi grup datateam
chmod 2775 /opt/nusantara-portal
chmod 2775 /opt/nusantara-portal/logs
chmod 2775 /var/www/nusantara-portal
chmod 2775 /var/www/nusantara-portal/downloads
chmod 2775 /srv/git

# Folder internal proyek & backup dengan izin 750
chmod 750 \
    /opt/nusantara-portal/scripts \
    /opt/nusantara-portal/scripts/pipeline \
    /opt/nusantara-portal/scripts/sysadmin \
    /opt/nusantara-portal/scripts/devops \
    /opt/nusantara-portal/web \
    /opt/nusantara-portal/config \
    /opt/nusantara-portal/config/apache \
    /opt/nusantara-portal/config/cron \
    /opt/nusantara-portal/data \
    /opt/nusantara-portal/data/raw \
    /opt/nusantara-portal/data/processed \
    /opt/nusantara-portal/data/summary \
    /var/backups/nusantara-portal

echo "=== [5/6] Mengaktifkan Port 8080 di Apache (tanpa mematikan site lama) ==="
PORTS_CONF="/etc/apache2/ports.conf"
if ! grep -Eq '^\s*Listen\s+8080\b' "${PORTS_CONF}"; then
    echo "Listen 8080" >> "${PORTS_CONF}"
    echo "Berhasil menambahkan 'Listen 8080' ke ${PORTS_CONF}."
else
    echo "'Listen 8080' sudah terdaftar di ${PORTS_CONF}, dilewati."
fi

cp "${REPO_APACHE_CONF}" /etc/apache2/sites-available/nusantara-portal.conf
chmod 644 /etc/apache2/sites-available/nusantara-portal.conf

# Aktifkan virtual host proyek TANPA menonaktifkan 000-default.conf (Port 80)
a2ensite nusantara-portal.conf >/dev/null

echo "=== [6/6] Validasi konfigurasi Apache & Reload service ==="
apache2ctl configtest
systemctl reload apache2

echo ""
echo "[SUKSES] Setup server selesai!"
echo "PENTING: Silakan LOGOUT dan LOGIN ULANG Debian agar keanggotaan grup 'datateam' & 'adm' aktif."
