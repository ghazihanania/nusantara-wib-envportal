#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C
export TZ="Asia/Jakarta"

# ==============================================================================
# Nusantara-WIB EnvPortal - Data Transformation (Silver & Gold Layer)
# Role   : Data Engineer (Davin)
# Engine : 100% Bash & Linux Pipeline (jq, awk, sed, grep, cut, sort, uniq, head)
# ==============================================================================

BASE_DIR="/opt/nusantara-portal"
TODAY_SLASH="$(date +%Y/%m/%d)"
TODAY_DASH="$(date +%Y-%m-%d)"

RAW_DIR="${BASE_DIR}/data/raw/${TODAY_SLASH}"
PROC_DIR="${BASE_DIR}/data/processed/${TODAY_SLASH}"
SUM_DIR="${BASE_DIR}/data/summary"
LOG_DIR="${BASE_DIR}/logs"
LOG_FILE="${LOG_DIR}/pipeline.log"

WEATHER_RAW="${RAW_DIR}/weather_raw.json"
AQ_RAW="${RAW_DIR}/air_quality_raw.json"
APACHE_RAW="${RAW_DIR}/apache_access_raw.log"

mkdir -p "$PROC_DIR" "$SUM_DIR" "$LOG_DIR"
chmod 750 "$PROC_DIR" 2>/dev/null || true

TMP_SUFFIX=".tmp.$$"
TMP_FILES=()

cleanup_tmp() {
    if [[ ${#TMP_FILES[@]} -gt 0 ]]; then
        rm -f "${TMP_FILES[@]}" 2>/dev/null || true
    fi
}
trap cleanup_tmp EXIT

log_msg() {
    local level="$1"
    local msg="$2"
    printf '[%s] [%s] [transform.sh] %s\n' "$(date '+%Y-%m-%d %H:%M:%S WIB')" "$level" "$msg" >> "$LOG_FILE"
}

# ------------------------------------------------------------------------------
# 0. Validasi File Bronze
# ------------------------------------------------------------------------------
if [[ ! -s "$WEATHER_RAW" ]] || [[ ! -s "$AQ_RAW" ]]; then
    log_msg "ERROR" "File Bronze tidak ditemukan atau kosong di ${RAW_DIR}. Jalankan ingest.sh terlebih dahulu."
    echo "[ERROR] File Bronze tidak ditemukan di ${RAW_DIR}." >&2
    exit 1
fi

if ! jq -e 'type == "array" and length >= 3' "$WEATHER_RAW" >/dev/null 2>&1; then
    log_msg "ERROR" "Format JSON tidak valid pada ${WEATHER_RAW}."
    echo "[ERROR] Format JSON tidak valid pada ${WEATHER_RAW}." >&2
    exit 1
fi

if ! jq -e 'type == "array" and length >= 3' "$AQ_RAW" >/dev/null 2>&1; then
    log_msg "ERROR" "Format JSON tidak valid pada ${AQ_RAW}."
    echo "[ERROR] Format JSON tidak valid pada ${AQ_RAW}." >&2
    exit 1
fi

if [[ ! -f "$APACHE_RAW" ]]; then
    : > "$APACHE_RAW"
fi

# ------------------------------------------------------------------------------
# 1. Transform current_env.csv (Silver) & current_env_latest.csv (Gold)
# ------------------------------------------------------------------------------
CURR_PROC="${PROC_DIR}/current_env.csv"
CURR_SUM="${SUM_DIR}/current_env_latest.csv"
CURR_TMP="${CURR_PROC}${TMP_SUFFIX}"
CURR_SUM_TMP="${CURR_SUM}${TMP_SUFFIX}"
TMP_FILES+=("$CURR_TMP" "$CURR_SUM_TMP")

jq -rn --slurpfile w "$WEATHER_RAW" --slurpfile aq "$AQ_RAW" '
    ["Mojokerto", "Jakarta", "Bengkulu"] as $cities |
    ["Pedalaman Jawa Timur", "Megapolitan Pesisir Utara", "Pesisir Barat Sumatra"] as $regions |
    range(0; 3) as $i |
    ($w[0][$i].current // {}) as $wc |
    ($aq[0][$i].current // {}) as $ac |
    [
        ($wc.time // "null"),
        $cities[$i],
        $regions[$i],
        (if $wc.temperature_2m == null then "null" else $wc.temperature_2m end),
        (if $wc.relative_humidity_2m == null then "null" else $wc.relative_humidity_2m end),
        (if $wc.precipitation == null then "null" else $wc.precipitation end),
        (if $wc.wind_speed_10m == null then "null" else $wc.wind_speed_10m end),
        (if $ac.pm2_5 == null then "null" else $ac.pm2_5 end),
        (if $ac.pm10 == null then "null" else $ac.pm10 end),
        (if $ac.us_aqi == null then "null" else $ac.us_aqi end)
    ] | map(tostring) | join(",")
' \
| sed 's/\r$//; s/ *, */,/g' \
| awk -F',' '
    BEGIN {
        OFS = ","
        print "timestamp_wib,city,region_type,temperature_c,humidity_pct,precipitation_mm,wind_kmh,pm2_5,pm10,us_aqi,aqi_category"
    }
    function is_num(v) {
        return (v ~ /^-?[0-9]+(\.[0-9]+)?$/)
    }
    {
        ts   = $1
        city = $2
        reg  = $3
        temp = is_num($4)  ? sprintf("%.1f", $4 + 0)  : $4
        hum  = is_num($5)  ? sprintf("%.0f", $5 + 0)  : $5
        prec = is_num($6)  ? sprintf("%.2f", $6 + 0)  : $6
        wind = is_num($7)  ? sprintf("%.1f", $7 + 0)  : $7
        pm25 = is_num($8)  ? sprintf("%.1f", $8 + 0)  : $8
        pm10 = is_num($9)  ? sprintf("%.1f", $9 + 0)  : $9
        aqi  = is_num($10) ? sprintf("%.0f", $10 + 0) : $10

        if (!is_num($10) || ($10 + 0) < 0) {
            cat = "Tidak Diketahui"
        } else {
            av = $10 + 0
            if (av <= 50)       cat = "Baik"
            else if (av <= 100) cat = "Sedang"
            else if (av <= 150) cat = "Tidak Sehat Sensitif"
            else if (av <= 200) cat = "Tidak Sehat"
            else                cat = "Sangat Tidak Sehat"
        }
        print ts, city, reg, temp, hum, prec, wind, pm25, pm10, aqi, cat
    }
' > "$CURR_TMP"

mv -f "$CURR_TMP" "$CURR_PROC"
cp "$CURR_PROC" "$CURR_SUM_TMP"
mv -f "$CURR_SUM_TMP" "$CURR_SUM"

# ------------------------------------------------------------------------------
# 2. Transform hourly_weather.csv (Silver) & hourly_weather_latest.csv (Gold)
# ------------------------------------------------------------------------------
HOURLY_PROC="${PROC_DIR}/hourly_weather.csv"
HOURLY_SUM="${SUM_DIR}/hourly_weather_latest.csv"
HOURLY_TMP="${HOURLY_PROC}${TMP_SUFFIX}"
HOURLY_SUM_TMP="${HOURLY_SUM}${TMP_SUFFIX}"
TMP_FILES+=("$HOURLY_TMP" "$HOURLY_SUM_TMP")

jq -r '
    ["Mojokerto", "Jakarta", "Bengkulu"] as $cities |
    range(0; 3) as $i |
    .[$i].hourly as $h |
    range(0; ($h.time | length)) as $j |
    [
        ($h.time[$j] // "null"),
        $cities[$i],
        (if $h.temperature_2m[$j] == null then "null" else $h.temperature_2m[$j] end),
        (if $h.relative_humidity_2m[$j] == null then "null" else $h.relative_humidity_2m[$j] end),
        (if $h.precipitation[$j] == null then "null" else $h.precipitation[$j] end),
        (if $h.wind_speed_10m[$j] == null then "null" else $h.wind_speed_10m[$j] end)
    ] | map(tostring) | join(",")
' "$WEATHER_RAW" \
| sed 's/\r$//; s/ *, */,/g' \
| awk -F',' '
    BEGIN {
        OFS = ","
        print "datetime_wib,city,temperature_c,humidity_pct,precipitation_mm,wind_kmh"
    }
    function is_num(v) {
        return (v ~ /^-?[0-9]+(\.[0-9]+)?$/)
    }
    {
        dt   = $1
        city = $2
        temp = is_num($3) ? sprintf("%.1f", $3 + 0) : $3
        hum  = is_num($4) ? sprintf("%.0f", $4 + 0) : $4
        prec = is_num($5) ? sprintf("%.2f", $5 + 0) : $5
        wind = is_num($6) ? sprintf("%.1f", $6 + 0) : $6
        print dt, city, temp, hum, prec, wind
    }
' > "$HOURLY_TMP"

mv -f "$HOURLY_TMP" "$HOURLY_PROC"
cp "$HOURLY_PROC" "$HOURLY_SUM_TMP"
mv -f "$HOURLY_SUM_TMP" "$HOURLY_SUM"

# ------------------------------------------------------------------------------
# 3. Data Quality Gate (Validasi anti-null & rentang wajar via awk)
# ------------------------------------------------------------------------------
read -r CURR_TOTAL CURR_VALID < <(
    awk -F',' '
        function is_num(v) { return (v ~ /^-?[0-9]+(\.[0-9]+)?$/) }
        NR == 1 { next }
        {
            total++
            ok = 1
            if (NF != 11) ok = 0
            for (i = 1; i <= NF; i++) {
                if ($i == "" || tolower($i) == "null") ok = 0
            }
            if (ok) {
                if (!is_num($4)  || ($4 + 0) < -10 || ($4 + 0) > 60)  ok = 0
                if (!is_num($5)  || ($5 + 0) < 0   || ($5 + 0) > 100) ok = 0
                if (!is_num($6)  || ($6 + 0) < 0) ok = 0
                if (!is_num($7)  || ($7 + 0) < 0) ok = 0
                if (!is_num($8)  || ($8 + 0) < 0) ok = 0
                if (!is_num($9)  || ($9 + 0) < 0) ok = 0
                if (!is_num($10) || ($10 + 0) < 0) ok = 0
            }
            if (ok) valid++
        }
        END { printf "%d %d\n", total + 0, valid + 0 }
    ' "$CURR_PROC"
)

read -r HOURLY_TOTAL HOURLY_VALID < <(
    awk -F',' '
        function is_num(v) { return (v ~ /^-?[0-9]+(\.[0-9]+)?$/) }
        NR == 1 { next }
        {
            total++
            ok = 1
            if (NF != 6) ok = 0
            for (i = 1; i <= NF; i++) {
                if ($i == "" || tolower($i) == "null") ok = 0
            }
            if (ok) {
                if (!is_num($3) || ($3 + 0) < -10 || ($3 + 0) > 60)  ok = 0
                if (!is_num($4) || ($4 + 0) < 0   || ($4 + 0) > 100) ok = 0
                if (!is_num($5) || ($5 + 0) < 0) ok = 0
                if (!is_num($6) || ($6 + 0) < 0) ok = 0
            }
            if (ok) valid++
        }
        END { printf "%d %d\n", total + 0, valid + 0 }
    ' "$HOURLY_PROC"
)

DQ_ROWS_VALID=$(( CURR_VALID + HOURLY_VALID ))
DQ_ROWS_TOTAL=$(( CURR_TOTAL + HOURLY_TOTAL ))

if [[ "$CURR_TOTAL" -eq 3 && "$HOURLY_TOTAL" -eq 72 && "$DQ_ROWS_VALID" -eq "$DQ_ROWS_TOTAL" ]]; then
    DQ_STATUS="PASS"
    log_msg "INFO" "Data Quality Gate PASS (${DQ_ROWS_VALID}/${DQ_ROWS_TOTAL} baris valid)."
else
    DQ_STATUS="WARN"
    log_msg "WARN" "Data Quality Gate WARN (${DQ_ROWS_VALID}/${DQ_ROWS_TOTAL} baris valid; current=${CURR_VALID}/${CURR_TOTAL}, hourly=${HOURLY_VALID}/${HOURLY_TOTAL})."
fi

# ------------------------------------------------------------------------------
# 4. history_env.csv & history_env_latest.csv (Idempotent Append Anti-Duplikat)
# ------------------------------------------------------------------------------
HIST_PROC="${PROC_DIR}/history_env.csv"
HIST_SUM="${SUM_DIR}/history_env_latest.csv"
HIST_TMP="${HIST_PROC}${TMP_SUFFIX}"
HIST_SUM_TMP="${HIST_SUM}${TMP_SUFFIX}"
TMP_FILES+=("$HIST_TMP" "$HIST_SUM_TMP")

if [[ -s "$HIST_PROC" ]]; then
    cp "$HIST_PROC" "$HIST_TMP"
else
    printf 'timestamp_wib,city,temperature_c,humidity_pct,pm2_5,us_aqi,aqi_category\n' > "$HIST_TMP"
fi

while IFS=',' read -r ts city _reg temp hum _prec _wind pm25 _pm10 aqi cat; do
    [[ -z "$ts" || -z "$city" ]] && continue
    if ! grep -q "^${ts},${city}," "$HIST_TMP"; then
        printf '%s,%s,%s,%s,%s,%s,%s\n' "$ts" "$city" "$temp" "$hum" "$pm25" "$aqi" "$cat" >> "$HIST_TMP"
    fi
done < <(tail -n +2 "$CURR_PROC")

mv -f "$HIST_TMP" "$HIST_PROC"
cp "$HIST_PROC" "$HIST_SUM_TMP"
mv -f "$HIST_SUM_TMP" "$HIST_SUM"

HISTORY_RECORDS_TODAY="$(awk 'NR > 1 && NF > 0 {c++} END {print c + 0}' "$HIST_PROC")"

# ------------------------------------------------------------------------------
# 5. stats_summary.csv (Agregasi Harian per Kota via awk)
# ------------------------------------------------------------------------------
STATS_SUM="${SUM_DIR}/stats_summary.csv"
STATS_TMP="${STATS_SUM}${TMP_SUFFIX}"
TMP_FILES+=("$STATS_TMP")

awk -F',' -v today="$TODAY_DASH" '
    BEGIN {
        OFS = ","
        order[1] = "Mojokerto"
        order[2] = "Jakarta"
        order[3] = "Bengkulu"
        print "date,city,temp_min_c,temp_max_c,temp_avg_c,humidity_avg_pct,max_wind_kmh,current_pm2_5,current_aqi,aqi_category"
    }
    function is_num(v) { return (v ~ /^-?[0-9]+(\.[0-9]+)?$/) }
    NR == FNR {
        if (FNR == 1) next
        c = $2
        cur_pm25[c] = $8
        cur_aqi[c]  = $10
        cur_cat[c]  = $11
        next
    }
    {
        if (FNR == 1) next
        c = $2
        if (is_num($3)) {
            t = $3 + 0
            if (!(c in t_cnt) || t < t_min[c]) t_min[c] = t
            if (!(c in t_cnt) || t > t_max[c]) t_max[c] = t
            t_sum[c] += t
            t_cnt[c]++
        }
        if (is_num($4)) {
            h_sum[c] += ($4 + 0)
            h_cnt[c]++
        }
        if (is_num($6)) {
            w = $6 + 0
            if (!(c in w_seen) || w > w_max[c]) {
                w_max[c] = w
                w_seen[c] = 1
            }
        }
    }
    END {
        for (i = 1; i <= 3; i++) {
            c = order[i]
            tmin = (t_cnt[c] > 0) ? sprintf("%.1f", t_min[c]) : "0.0"
            tmax = (t_cnt[c] > 0) ? sprintf("%.1f", t_max[c]) : "0.0"
            tavg = (t_cnt[c] > 0) ? sprintf("%.1f", t_sum[c] / t_cnt[c]) : "0.0"
            havg = (h_cnt[c] > 0) ? sprintf("%.1f", h_sum[c] / h_cnt[c]) : "0.0"
            wmax = (c in w_seen)  ? sprintf("%.1f", w_max[c]) : "0.0"
            pm25 = (c in cur_pm25) ? cur_pm25[c] : "0.0"
            aqi  = (c in cur_aqi)  ? cur_aqi[c]  : "0"
            cat  = (c in cur_cat)  ? cur_cat[c]  : "Tidak Diketahui"
            print today, c, tmin, tmax, tavg, havg, wmax, pm25, aqi, cat
        }
    }
' "$CURR_PROC" "$HOURLY_PROC" > "$STATS_TMP"

mv -f "$STATS_TMP" "$STATS_SUM"

# ------------------------------------------------------------------------------
# 6. apache_traffic.csv & apache_traffic_latest.csv (Aman Jika Log 0 Baris)
# ------------------------------------------------------------------------------
WEB_TOTAL_REQ=0
WEB_STATUS_2XX=0
WEB_STATUS_3XX=0
WEB_STATUS_4XX=0
WEB_STATUS_5XX=0
WEB_UNIQUE_IPS=0
WEB_TOP_IP="-"
WEB_TOP_PATH="-"

if [[ -s "$APACHE_RAW" ]]; then
    APACHE_PARSED_TMP="${PROC_DIR}/apache_parsed${TMP_SUFFIX}"
    TMP_FILES+=("$APACHE_PARSED_TMP")

    awk '
        NF > 0 {
            n = split($0, q, "\"")
            if (n >= 3) {
                split(q[1], p1, " ")
                ip = (p1[1] != "" ? p1[1] : "-")
                nr = split(q[2], req, " ")
                path = (nr >= 2 && req[2] != "" ? req[2] : "-")
                split(q[3], p3, " ")
                status = (p3[1] ~ /^[0-9][0-9][0-9]$/ ? p3[1] : "000")
                printf "%s\t%s\t%s\n", ip, status, path
            }
        }
    ' "$APACHE_RAW" > "$APACHE_PARSED_TMP"

    if [[ -s "$APACHE_PARSED_TMP" ]]; then
        WEB_TOTAL_REQ="$(wc -l < "$APACHE_PARSED_TMP" | tr -d ' ')"
        WEB_STATUS_2XX="$(cut -f2 "$APACHE_PARSED_TMP" | grep -Ec '^2' || true)"
        WEB_STATUS_3XX="$(cut -f2 "$APACHE_PARSED_TMP" | grep -Ec '^3' || true)"
        WEB_STATUS_4XX="$(cut -f2 "$APACHE_PARSED_TMP" | grep -Ec '^4' || true)"
        WEB_STATUS_5XX="$(cut -f2 "$APACHE_PARSED_TMP" | grep -Ec '^5' || true)"
        WEB_UNIQUE_IPS="$(cut -f1 "$APACHE_PARSED_TMP" | sort -u | wc -l | tr -d ' ')"

        WEB_TOP_IP="$({ cut -f1 "$APACHE_PARSED_TMP" | sort | uniq -c | sort -nr | head -n 1 | awk '{print $2}'; } || true)"
        WEB_TOP_PATH="$({ awk -F'\t' '$3 != "-" {print $3}' "$APACHE_PARSED_TMP" | sort | uniq -c | sort -nr | head -n 1 | awk '{print $2}'; } || true)"

        WEB_TOP_IP="$(printf '%s' "${WEB_TOP_IP:-}" | tr -d '\r\n"`$,\\')"
        WEB_TOP_PATH="$(printf '%s' "${WEB_TOP_PATH:-}" | tr -d '\r\n"`$,\\')"
        : "${WEB_TOP_IP:=-}"
        : "${WEB_TOP_PATH:=-}"
    fi
fi

APACHE_PROC="${PROC_DIR}/apache_traffic.csv"
APACHE_SUM="${SUM_DIR}/apache_traffic_latest.csv"
APACHE_TMP="${APACHE_PROC}${TMP_SUFFIX}"
APACHE_SUM_TMP="${APACHE_SUM}${TMP_SUFFIX}"
TMP_FILES+=("$APACHE_TMP" "$APACHE_SUM_TMP")

printf '%s\n' \
    "metric,value" \
    "total_requests,${WEB_TOTAL_REQ}" \
    "status_2xx,${WEB_STATUS_2XX}" \
    "status_3xx,${WEB_STATUS_3XX}" \
    "status_4xx,${WEB_STATUS_4XX}" \
    "status_5xx,${WEB_STATUS_5XX}" \
    "unique_ips,${WEB_UNIQUE_IPS}" \
    "top_ip,${WEB_TOP_IP}" \
    "top_path,${WEB_TOP_PATH}" \
    > "$APACHE_TMP"

mv -f "$APACHE_TMP" "$APACHE_PROC"
cp "$APACHE_PROC" "$APACHE_SUM_TMP"
mv -f "$APACHE_SUM_TMP" "$APACHE_SUM"

# ------------------------------------------------------------------------------
# 7. Ringkasan Global, Auto-Alert, & summary_latest.env (Gold)
# ------------------------------------------------------------------------------
IFS='|' read -r RAW_TS HOTTEST_CITY HOTTEST_TEMP COOLEST_CITY COOLEST_TEMP HIGHEST_AQI_CITY HIGHEST_AQI CLEANEST_AQI_CITY CLEANEST_AQI AVG_TEMP_ALL < <(
    awk -F',' '
        function is_num(v) { return (v ~ /^-?[0-9]+(\.[0-9]+)?$/) }
        NR == 1 { next }
        {
            if (raw_ts == "" && $1 != "" && tolower($1) != "null") raw_ts = $1
            city = $2

            if (is_num($4)) {
                t = $4 + 0
                if (t_cnt == 0 || t > hot_t)  { hot_t = t;  hot_c = city }
                if (t_cnt == 0 || t < cool_t) { cool_t = t; cool_c = city }
                t_sum += t
                t_cnt++
            }
            if (is_num($10)) {
                a = $10 + 0
                if (a_cnt == 0 || a > high_a)  { high_a = a;  high_c = city }
                if (a_cnt == 0 || a < clean_a) { clean_a = a; clean_c = city }
                a_cnt++
            }
        }
        END {
            if (raw_ts == "") raw_ts = "N/A"
            if (t_cnt > 0) {
                ht_s  = sprintf("%.1f", hot_t)
                ct_s  = sprintf("%.1f", cool_t)
                avg_s = sprintf("%.1f", t_sum / t_cnt)
            } else {
                hot_c = "N/A"; ht_s = "0.0"
                cool_c = "N/A"; ct_s = "0.0"
                avg_s = "0.0"
            }
            if (a_cnt > 0) {
                ha_s = sprintf("%.0f", high_a)
                ca_s = sprintf("%.0f", clean_a)
            } else {
                high_c = "N/A"; ha_s = "0"
                clean_c = "N/A"; ca_s = "0"
            }
            printf "%s|%s|%s|%s|%s|%s|%s|%s|%s|%s\n",
                raw_ts, hot_c, ht_s, cool_c, ct_s, high_c, ha_s, clean_c, ca_s, avg_s
        }
    ' "$CURR_PROC"
)

if [[ "$RAW_TS" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}$ ]]; then
    LAST_UPDATED="${RAW_TS/T/ } WIB"
else
    LAST_UPDATED="$(date '+%Y-%m-%d %H:%M WIB')"
fi

if [[ "$HIGHEST_AQI" =~ ^[0-9]+$ ]] && [[ "$HIGHEST_AQI" -gt 150 ]]; then
    ALERT_LEVEL="HIGH"
    ALERT_MESSAGE="Peringatan: Kualitas udara Tidak Sehat terdeteksi di ${HIGHEST_AQI_CITY} (US AQI ${HIGHEST_AQI})."
elif [[ "$HIGHEST_AQI" =~ ^[0-9]+$ ]] && [[ "$HIGHEST_AQI" -ge 101 ]]; then
    ALERT_LEVEL="MODERATE"
    ALERT_MESSAGE="Waspada: Kualitas udara Tidak Sehat bagi Kelompok Sensitif di ${HIGHEST_AQI_CITY} (US AQI ${HIGHEST_AQI})."
else
    ALERT_LEVEL="NORMAL"
    ALERT_MESSAGE="Aman: Seluruh 3 wilayah (Mojokerto, Jakarta, Bengkulu) berada dalam kategori kualitas udara Baik/Sedang."
fi

ENV_SUM="${SUM_DIR}/summary_latest.env"
ENV_TMP="${ENV_SUM}${TMP_SUFFIX}"
TMP_FILES+=("$ENV_TMP")

printf '%s\n' \
    "LAST_UPDATED=\"${LAST_UPDATED}\"" \
    "HOTTEST_CITY=\"${HOTTEST_CITY}\"" \
    "HOTTEST_TEMP=\"${HOTTEST_TEMP}\"" \
    "COOLEST_CITY=\"${COOLEST_CITY}\"" \
    "COOLEST_TEMP=\"${COOLEST_TEMP}\"" \
    "HIGHEST_AQI_CITY=\"${HIGHEST_AQI_CITY}\"" \
    "HIGHEST_AQI=\"${HIGHEST_AQI}\"" \
    "CLEANEST_AQI_CITY=\"${CLEANEST_AQI_CITY}\"" \
    "CLEANEST_AQI=\"${CLEANEST_AQI}\"" \
    "AVG_TEMP_ALL=\"${AVG_TEMP_ALL}\"" \
    "DQ_STATUS=\"${DQ_STATUS}\"" \
    "DQ_ROWS_VALID=\"${DQ_ROWS_VALID}\"" \
    "ALERT_LEVEL=\"${ALERT_LEVEL}\"" \
    "ALERT_MESSAGE=\"${ALERT_MESSAGE}\"" \
    "HISTORY_RECORDS_TODAY=\"${HISTORY_RECORDS_TODAY}\"" \
    "WEB_TOTAL_REQ=\"${WEB_TOTAL_REQ}\"" \
    "WEB_STATUS_2XX=\"${WEB_STATUS_2XX}\"" \
    "WEB_STATUS_4XX=\"${WEB_STATUS_4XX}\"" \
    "WEB_STATUS_5XX=\"${WEB_STATUS_5XX}\"" \
    "WEB_UNIQUE_IPS=\"${WEB_UNIQUE_IPS}\"" \
    "WEB_TOP_IP=\"${WEB_TOP_IP}\"" \
    "WEB_TOP_PATH=\"${WEB_TOP_PATH}\"" \
    > "$ENV_TMP"

mv -f "$ENV_TMP" "$ENV_SUM"

# ------------------------------------------------------------------------------
# 8. Hak Akses Output (chmod 640) & Catat Log Sukses
# ------------------------------------------------------------------------------
chmod 640 \
    "$CURR_PROC" \
    "$HOURLY_PROC" \
    "$HIST_PROC" \
    "$APACHE_PROC" \
    "$CURR_SUM" \
    "$HOURLY_SUM" \
    "$HIST_SUM" \
    "$STATS_SUM" \
    "$APACHE_SUM" \
    "$ENV_SUM"

chmod 640 "$LOG_FILE" 2>/dev/null || true

log_msg "INFO" "Transform selesai sukses: DQ=${DQ_STATUS}(${DQ_ROWS_VALID}), ALERT=${ALERT_LEVEL}, HIST=${HISTORY_RECORDS_TODAY}, WEB_REQ=${WEB_TOTAL_REQ}."
