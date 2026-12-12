#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C
export TZ="Asia/Jakarta"

LOG_DIR="/opt/nusantara-portal/logs"
LOG_FILE="${LOG_DIR}/pipeline.log"

DNS_HOSTS=(
    "api.open-meteo.com"
    "air-quality-api.open-meteo.com"
)

WEATHER_HEALTH_URL="https://api.open-meteo.com/v1/forecast?latitude=-7.4722&longitude=112.4336&current=temperature_2m"
AIR_HEALTH_URL="https://air-quality-api.open-meteo.com/v1/air-quality?latitude=-7.4722&longitude=112.4336&current=us_aqi"

mkdir -p "$LOG_DIR"

log() {
    local level="$1"
    local message="$2"
    local line
    line="[$(date '+%Y-%m-%d %H:%M:%S WIB')] [${level}] [check_network] ${message}"
    printf '%s\n' "$line" >> "$LOG_FILE"
    chmod 640 "$LOG_FILE" 2>/dev/null || true
    if [[ -t 1 ]]; then
        printf '%s\n' "$line"
    fi
}

FAILED=0

log "INFO" "Memulai pengecekan jaringan (DNS, ICMP, HTTP 200)..."

# 1. Cek Resolusi DNS
for host in "${DNS_HOSTS[@]}"; do
    resolved_ip=""
    if resolved_ip=$(getent hosts "$host" 2>/dev/null | awk 'NR==1 {print $1}') && [[ -n "$resolved_ip" ]]; then
        log "INFO" "DNS OK: ${host} -> ${resolved_ip}"
    else
        log "ERROR" "DNS GAGAL: tidak dapat me-resolve ${host}"
        FAILED=1
    fi
done

# 2. Cek ICMP (informasional/non-fatal - tidak menggagalkan pipeline jika Wi-Fi memblokir ping)
if command -v ping >/dev/null 2>&1; then
    if ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1; then
        log "INFO" "ICMP OK: ping 1.1.1.1 berhasil"
    else
        log "WARN" "ICMP diblokir/tidak merespons (1.1.1.1) - diabaikan, lanjut cek HTTP"
    fi
else
    log "WARN" "Perintah ping tidak tersedia - cek ICMP dilewati"
fi

# 3. Cek HTTP Status 200 ke 2 URL health-check resmi Open-Meteo
check_http() {
    local label="$1"
    local url="$2"
    local http_code="000"

    http_code=$(curl -4 -sS --connect-timeout 10 --max-time 20 --retry 2 --retry-delay 2 -o /dev/null -w "%{http_code}" "$url" 2>/dev/null) || http_code="000"

    if [[ "$http_code" == "200" ]]; then
        log "INFO" "HTTP OK: ${label} mengembalikan status ${http_code}"
    else
        log "ERROR" "HTTP GAGAL: ${label} mengembalikan status ${http_code} (diharapkan 200)"
        FAILED=1
    fi
}

check_http "Weather API" "$WEATHER_HEALTH_URL"
check_http "Air Quality API" "$AIR_HEALTH_URL"

# 4. Keputusan akhir & exit code
if [[ "$FAILED" -ne 0 ]]; then
    log "ERROR" "Network check failed"
    exit 1
fi

log "INFO" "Network check OK"
exit 0
