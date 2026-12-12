#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C
export TZ="Asia/Jakarta"

BASE_DIR="/opt/nusantara-portal"
LOG_DIR="${BASE_DIR}/logs"
LOG_FILE="${LOG_DIR}/pipeline.log"
TODAY_PATH="$(date +%Y/%m/%d)"
RAW_DIR="${BASE_DIR}/data/raw/${TODAY_PATH}"
APACHE_LOG="/var/log/apache2/access.log"

WEATHER_API_URL="https://api.open-meteo.com/v1/forecast?latitude=-7.4722,-6.2088,-3.7928&longitude=112.4336,106.8456,102.2608&current=temperature_2m,relative_humidity_2m,precipitation,wind_speed_10m&hourly=temperature_2m,relative_humidity_2m,precipitation,wind_speed_10m&forecast_days=1&timezone=Asia%2FJakarta"
AIR_QUALITY_API_URL="https://air-quality-api.open-meteo.com/v1/air-quality?latitude=-7.4722,-6.2088,-3.7928&longitude=112.4336,106.8456,102.2608&current=pm10,pm2_5,us_aqi&forecast_days=1&timezone=Asia%2FJakarta"

mkdir -p "$LOG_DIR" "$RAW_DIR"
chmod 750 "$RAW_DIR" 2>/dev/null || true

cleanup_tmp() {
    rm -f "${RAW_DIR}/weather_raw.json.tmp" \
          "${RAW_DIR}/air_quality_raw.json.tmp" \
          "${RAW_DIR}/apache_access_raw.log.tmp"
}
trap cleanup_tmp EXIT

log() {
    local level="$1"
    local message="$2"
    local line
    line="[$(date '+%Y-%m-%d %H:%M:%S WIB')] [${level}] [ingest] ${message}"
    printf '%s\n' "$line" >> "$LOG_FILE"
    chmod 640 "$LOG_FILE" 2>/dev/null || true
    if [[ -t 1 ]]; then
        printf '%s\n' "$line"
    fi
}

for cmd in curl jq; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        log "ERROR" "Perintah wajib '${cmd}' tidak ditemukan. Install dengan: sudo apt install -y ${cmd}"
        exit 1
    fi
done

fetch_json() {
    local label="$1"
    local url="$2"
    local target_file="$3"
    local tmp_file="${target_file}.tmp"

    rm -f "$tmp_file"

    if ! curl -4 -fsS --connect-timeout 10 --max-time 25 --retry 3 --retry-delay 2 "$url" -o "$tmp_file"; then
        rm -f "$tmp_file"
        log "ERROR" "Gagal mengunduh ${label} dari Open-Meteo API"
        return 1
    fi

    if ! jq empty "$tmp_file" >/dev/null 2>&1; then
        rm -f "$tmp_file"
        log "ERROR" "Validasi JSON gagal (jq empty) untuk ${label}"
        return 1
    fi

    local city_count
    city_count=$(jq 'if type == "array" then length else 0 end' "$tmp_file" 2>/dev/null) || city_count="0"
    if [[ "$city_count" != "3" ]]; then
        rm -f "$tmp_file"
        log "ERROR" "Struktur JSON ${label} tidak valid (jumlah kota=${city_count}, seharusnya 3)"
        return 1
    fi

    mv -f "$tmp_file" "$target_file"
    chmod 640 "$target_file"
    log "INFO" "Berhasil ingest ${label} (${city_count} kota) -> ${target_file}"
}

log "INFO" "Memulai proses ingest Bronze Layer ke ${RAW_DIR}..."

# 1. Tarik data eksternal Open-Meteo (Weather & Air Quality untuk 3 kota: Mojokerto, Jakarta, Bengkulu)
fetch_json "Weather API" "$WEATHER_API_URL" "${RAW_DIR}/weather_raw.json"
fetch_json "Air Quality API" "$AIR_QUALITY_API_URL" "${RAW_DIR}/air_quality_raw.json"

# 2. Tarik data internal Apache Access Log (maks 1000 baris terakhir, aman jika kosong/belum terbaca)
APACHE_TARGET="${RAW_DIR}/apache_access_raw.log"
APACHE_TMP="${APACHE_TARGET}.tmp"

if [[ -f "$APACHE_LOG" && -r "$APACHE_LOG" ]]; then
    if [[ -s "$APACHE_LOG" ]]; then
        tail -n 1000 "$APACHE_LOG" > "$APACHE_TMP"
        mv -f "$APACHE_TMP" "$APACHE_TARGET"
        line_count=$(wc -l < "$APACHE_TARGET" | tr -d ' ')
        log "INFO" "Berhasil ingest Apache access log (${line_count} baris) -> ${APACHE_TARGET}"
    else
        : > "$APACHE_TMP"
        mv -f "$APACHE_TMP" "$APACHE_TARGET"
        log "WARN" "Apache access log (${APACHE_LOG}) masih kosong (0 baris); membuat file kosong ${APACHE_TARGET}"
    fi
else
    : > "$APACHE_TMP"
    mv -f "$APACHE_TMP" "$APACHE_TARGET"
    log "WARN" "Apache access log (${APACHE_LOG}) belum ada atau belum terbaca (pastikan user masuk grup adm); membuat file kosong ${APACHE_TARGET}"
fi

# 3. Pastikan seluruh file Bronze berizin 640
chmod 640 "${RAW_DIR}/weather_raw.json" "${RAW_DIR}/air_quality_raw.json" "${RAW_DIR}/apache_access_raw.log"

log "INFO" "Ingest Bronze Layer selesai sukses"
exit 0
