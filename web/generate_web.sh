#!/usr/bin/env bash
set -euo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export LC_ALL=C
export TZ="Asia/Jakarta"
shopt -u patsub_replacement 2>/dev/null || true

# ==============================================================================
# Nusantara-WIB EnvPortal v2 - Static Portal & Multi-Chart SVG Generator
# 100% Native Bash + awk (mawk/gawk) | Atomic Write | Zero JS/CDN | Zero Root
# ==============================================================================

BASE_DIR="${NUSANTARA_BASE_DIR:-/opt/nusantara-portal}"
WEB_SRC_DIR="${BASE_DIR}/web"
SUM_DIR="${BASE_DIR}/data/summary"
LOG_DIR="${BASE_DIR}/logs"

WWW_DIR="${NUSANTARA_WWW_DIR:-/var/www/nusantara-portal}"
DL_DIR="${WWW_DIR}/downloads"

TEMPLATE_FILE="${WEB_SRC_DIR}/template.html"
CSS_SRC="${WEB_SRC_DIR}/style.css"
SUMMARY_ENV="${SUM_DIR}/summary_latest.env"
RESOURCE_ENV="${LOG_DIR}/resource_latest.env"

CURR_CSV="${SUM_DIR}/current_env_latest.csv"
HOURLY_CSV="${SUM_DIR}/hourly_weather_latest.csv"
STATS_CSV="${SUM_DIR}/stats_summary.csv"
HIST_CSV="${SUM_DIR}/history_env_latest.csv"
APACHE_CSV="${SUM_DIR}/apache_traffic_latest.csv"

mkdir -p "$WWW_DIR" "$DL_DIR"

TMP_SUFFIX=".tmp.$$"
TMP_FILES=()

cleanup_tmp() {
    if [[ ${#TMP_FILES[@]} -gt 0 ]]; then
        rm -f "${TMP_FILES[@]}" 2>/dev/null || true
    fi
}
trap cleanup_tmp EXIT

if [[ ! -r "$TEMPLATE_FILE" ]]; then
    echo "[ERROR] Template tidak ditemukan: ${TEMPLATE_FILE}" >&2
    exit 1
fi

# ------------------------------------------------------------------------------
# 1. Nilai Default Aman & Load summary_latest.env + resource_latest.env
# ------------------------------------------------------------------------------
LAST_UPDATED="Belum tersedia"
HOTTEST_CITY="N/A"
HOTTEST_TEMP="0.0"
COOLEST_CITY="N/A"
COOLEST_TEMP="0.0"
HIGHEST_AQI_CITY="N/A"
HIGHEST_AQI="0"
CLEANEST_AQI_CITY="N/A"
CLEANEST_AQI="0"
AVG_TEMP_ALL="0.0"
DQ_STATUS="WARN"
DQ_ROWS_VALID="0"
ALERT_LEVEL="NORMAL"
ALERT_MESSAGE="Menunggu data pertama dari pipeline Nusantara-WIB EnvPortal."
HISTORY_RECORDS_TODAY="0"
WEB_TOTAL_REQ="0"
WEB_STATUS_2XX="0"
WEB_STATUS_4XX="0"
WEB_STATUS_5XX="0"
WEB_UNIQUE_IPS="0"
WEB_TOP_IP="-"
WEB_TOP_PATH="-"

LAST_RUN_TIME="Belum pernah dijalankan"
PIPELINE_STATUS="PENDING"
PIPELINE_DURATION_SEC="0"
CPU_USAGE_PCT="0.0"
RAM_USED_MB="0"
RAM_TOTAL_MB="0"
RAM_USAGE_PCT="0.0"
DISK_USAGE_PCT="0"
LAST_BACKUP_FILE="Belum ada"

if [[ -r "$SUMMARY_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$SUMMARY_ENV"
fi

if [[ -r "$RESOURCE_ENV" ]]; then
    # shellcheck disable=SC1090
    source "$RESOURCE_ENV"
fi

html_escape() {
    local s="$1"
    s="${s//&/&amp;}"
    s="${s//</&lt;}"
    s="${s//>/&gt;}"
    s="${s//\"/&quot;}"
    printf '%s' "$s"
}

clamp_pct() {
    awk -v v="${1:-0}" '
        BEGIN {
            if (v !~ /^-?[0-9]+(\.[0-9]+)?$/) { print "0.0"; exit }
            n = v + 0
            if (n < 0) n = 0
            if (n > 100) n = 100
            printf "%.1f", n
        }
    '
}

res_level_class() {
    awk -v v="${1:-0}" '
        BEGIN {
            if (v !~ /^-?[0-9]+(\.[0-9]+)?$/) { print "res-low"; exit }
            n = v + 0
            if (n >= 85)      print "res-high"
            else if (n >= 70) print "res-mid"
            else              print "res-low"
        }
    '
}

case "${DQ_STATUS}" in
    PASS) DQ_CLASS="dq-pass" ;;
    *)    DQ_CLASS="dq-warn" ;;
esac

case "${ALERT_LEVEL}" in
    HIGH)     ALERT_CLASS="alert-high" ;;
    MODERATE) ALERT_CLASS="alert-moderate" ;;
    *)        ALERT_CLASS="alert-normal" ;;
esac

case "${PIPELINE_STATUS}" in
    SUCCESS) PIPELINE_STATUS_CLASS="status-ok" ;;
    *)       PIPELINE_STATUS_CLASS="status-err" ;;
esac

CPU_BAR_W="$(clamp_pct "$CPU_USAGE_PCT")"
RAM_BAR_W="$(clamp_pct "$RAM_USAGE_PCT")"
DISK_BAR_W="$(clamp_pct "$DISK_USAGE_PCT")"

CPU_BAR_CLASS="$(res_level_class "$CPU_USAGE_PCT")"
RAM_BAR_CLASS="$(res_level_class "$RAM_USAGE_PCT")"
DISK_BAR_CLASS="$(res_level_class "$DISK_USAGE_PCT")"

read -r WEB_2XX_PCT WEB_4XX_PCT WEB_5XX_PCT WEB_EMPTY_PCT < <(
    awk -v tot="${WEB_TOTAL_REQ:-0}" -v s2="${WEB_STATUS_2XX:-0}" -v s4="${WEB_STATUS_4XX:-0}" -v s5="${WEB_STATUS_5XX:-0}" '
        BEGIN {
            if (tot !~ /^[0-9]+$/ || (tot + 0) <= 0) {
                print "0.0 0.0 0.0 100.0"
                exit
            }
            t = tot + 0
            p2 = ((s2 + 0) / t) * 100
            p4 = ((s4 + 0) / t) * 100
            p5 = ((s5 + 0) / t) * 100
            if (p2 < 0) p2 = 0
            if (p4 < 0) p4 = 0
            if (p5 < 0) p5 = 0
            rem = 100 - p2 - p4 - p5
            if (rem < 0) rem = 0
            printf "%.1f %.1f %.1f %.1f\n", p2, p4, p5, rem
        }
    '
)

# ------------------------------------------------------------------------------
# 2. SVG 1: Grafik Garis Suhu 24 Jam (Shaded Siang 06-18 + Callout Puncak)
# ------------------------------------------------------------------------------
HOURLY_TEMP_TMP="${WWW_DIR}/hourly_temp${TMP_SUFFIX}"
TMP_FILES+=("$HOURLY_TEMP_TMP")

if [[ -s "$HOURLY_CSV" ]]; then
    awk -F',' '
        function is_num(v) { return (v ~ /^-?[0-9]+(\.[0-9]+)?$/) }
        BEGIN {
            cities[1] = "Mojokerto"; col[1] = "#d95f02"
            cities[2] = "Jakarta";   col[2] = "#1d4ed8"
            cities[3] = "Bengkulu";  col[3] = "#0f766e"
            g_cnt = 0
            max_pts_city = 0
            peak_city = ""; peak_h = 0; peak_val = -999
        }
        NR == 1 { next }
        {
            sub(/\r$/, "")
            dt = $1; c = $2; tv = $3
            if (!is_num(tv)) next
            if (split(dt, p, "T") < 2) next
            split(p[2], hm, ":")
            h = hm[1] + 0
            if (h < 0 || h > 23) next
            t = tv + 0
            if (!((c, h) in has)) {
                c_pts[c]++
                if (c_pts[c] > max_pts_city) max_pts_city = c_pts[c]
            }
            temp[c, h] = t
            has[c, h] = 1
            if (!(c in c_cnt) || t < c_min[c]) c_min[c] = t
            if (!(c in c_cnt) || t > c_max[c]) { c_max[c] = t; c_max_h[c] = h }
            c_cnt[c]++
            if (g_cnt == 0 || t < g_min) g_min = t
            if (g_cnt == 0 || t > g_max) { g_max = t; peak_val = t; peak_city = c; peak_h = h }
            g_cnt++
        }
        END {
            if (g_cnt == 0 || max_pts_city < 2) {
                print "<div class=\"chart-empty\">Menunggu rangkaian data per jam (24 jam) dari hourly_weather_latest.csv...</div>"
                exit
            }

            ymin = int(g_min) - 1
            ymax = int(g_max) + 2
            if (ymax - ymin < 4) ymax = ymin + 4

            w = 920; ht = 224
            left = 46; right = 898; top = 30; bottom = 190
            pw = right - left
            ph = bottom - top

            day_x1 = left + (6 / 23.0) * pw
            day_x2 = left + (18 / 23.0) * pw

            print "<div class=\"chart-svg-wrap chart-svg-wide\">"
            printf "<svg width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\" role=\"img\" aria-label=\"Grafik garis suhu 24 jam Mojokerto, Jakarta, dan Bengkulu\">\n", w, ht, w, ht
            printf "  <rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\" fill=\"#f8fafc\" stroke=\"#d8e0e8\" stroke-width=\"1\"/>\n", left, top, pw, ph
            printf "  <rect x=\"%.1f\" y=\"%d\" width=\"%.1f\" height=\"%d\" fill=\"#fffbeb\"/>\n", day_x1, top + 1, day_x2 - day_x1, ph - 2
            printf "  <text x=\"%.1f\" y=\"%d\" text-anchor=\"start\" font-family=\"monospace\" font-size=\"9.5\" fill=\"#b45309\" opacity=\"0.85\">SIANG 06:00-18:00 WIB</text>\n", day_x1 + 6, top + 13

            for (k = 0; k <= 4; k++) {
                yv = ymin + (ymax - ymin) * (k / 4.0)
                yy = bottom - (k / 4.0) * ph
                if (k > 0 && k < 4) {
                    printf "  <line x1=\"%d\" y1=\"%.1f\" x2=\"%d\" y2=\"%.1f\" stroke=\"#e2e8f0\" stroke-width=\"1\" stroke-dasharray=\"3,3\"/>\n", left, yy, right, yy
                }
                printf "  <text x=\"%d\" y=\"%.1f\" text-anchor=\"end\" font-family=\"monospace\" font-size=\"10.5\" fill=\"#64748b\">%.0f&#176;C</text>\n", left - 8, yy + 3.5, yv
            }

            ticks[1] = 0; ticks[2] = 3; ticks[3] = 6; ticks[4] = 9
            ticks[5] = 12; ticks[6] = 15; ticks[7] = 18; ticks[8] = 21; ticks[9] = 23
            for (ti = 1; ti <= 9; ti++) {
                hh = ticks[ti]
                xx = left + (hh / 23.0) * pw
                if (hh > 0 && hh < 23) {
                    printf "  <line x1=\"%.1f\" y1=\"%d\" x2=\"%.1f\" y2=\"%d\" stroke=\"#e8eef4\" stroke-width=\"1\"/>\n", xx, top, xx, bottom
                }
                printf "  <text x=\"%.1f\" y=\"%d\" text-anchor=\"middle\" font-family=\"monospace\" font-size=\"10.5\" fill=\"#64748b\">%02d:00</text>\n", xx, bottom + 19, hh
            }

            # Soft subtle translucent fill beneath curves
            for (ci = 1; ci <= 3; ci++) {
                c = cities[ci]
                pts = ""; fx = ""; lx = ""
                for (h = 0; h <= 23; h++) {
                    if ((c, h) in has) {
                        xx = left + (h / 23.0) * pw
                        yy = bottom - ((temp[c, h] - ymin) / (ymax - ymin)) * ph
                        if (fx == "") fx = sprintf("%.1f", xx)
                        lx = sprintf("%.1f", xx)
                        pstr = sprintf("%.1f,%.1f", xx, yy)
                        pts = (pts == "") ? pstr : (pts " " pstr)
                    }
                }
                if (pts != "" && fx != lx) {
                    printf "  <polygon fill=\"%s\" fill-opacity=\"0.05\" points=\"%s,%d %s %s,%d\"/>\n", col[ci], fx, bottom, pts, lx, bottom
                }
            }

            # Crisp solid polylines + 3h nodes + peak nodes
            for (ci = 1; ci <= 3; ci++) {
                c = cities[ci]
                pts = ""
                for (h = 0; h <= 23; h++) {
                    if ((c, h) in has) {
                        xx = left + (h / 23.0) * pw
                        yy = bottom - ((temp[c, h] - ymin) / (ymax - ymin)) * ph
                        pstr = sprintf("%.1f,%.1f", xx, yy)
                        pts = (pts == "") ? pstr : (pts " " pstr)
                    }
                }
                if (pts != "") {
                    printf "  <polyline fill=\"none\" stroke=\"%s\" stroke-width=\"2.2\" stroke-linejoin=\"round\" stroke-linecap=\"round\" points=\"%s\"/>\n", col[ci], pts
                    for (h = 0; h <= 23; h++) {
                        if ((c, h) in has && (h % 3 == 0 || h == 23)) {
                            dx = left + (h / 23.0) * pw
                            dy = bottom - ((temp[c, h] - ymin) / (ymax - ymin)) * ph
                            printf "  <circle cx=\"%.1f\" cy=\"%.1f\" r=\"2.7\" fill=\"#ffffff\" stroke=\"%s\" stroke-width=\"1.8\"/>\n", dx, dy, col[ci]
                        }
                    }
                    ph_h = c_max_h[c]
                    px = left + (ph_h / 23.0) * pw
                    py = bottom - ((c_max[c] - ymin) / (ymax - ymin)) * ph
                    printf "  <circle cx=\"%.1f\" cy=\"%.1f\" r=\"4.3\" fill=\"%s\" stroke=\"#ffffff\" stroke-width=\"1.6\"/>\n", px, py, col[ci]
                }
            }

            # Single clean callout badge strictly above plot border (zero overlap!)
            if (peak_city != "") {
                gpx = left + (peak_h / 23.0) * pw
                gpy = bottom - ((peak_val - ymin) / (ymax - ymin)) * ph
                bx = gpx - 80
                if (bx < left) bx = left
                if (bx + 160 > right) bx = right - 160
                printf "  <line x1=\"%.1f\" y1=\"23\" x2=\"%.1f\" y2=\"%.1f\" stroke=\"#0f2942\" stroke-width=\"1\" stroke-dasharray=\"2,2\" opacity=\"0.55\"/>\n", gpx, gpx, gpy - 5
                printf "  <rect x=\"%.1f\" y=\"4\" width=\"160\" height=\"19\" rx=\"3\" fill=\"#0f2942\"/>\n", bx
                printf "  <text x=\"%.1f\" y=\"16.5\" text-anchor=\"middle\" font-family=\"monospace\" font-size=\"9.5\" font-weight=\"700\" fill=\"#ffffff\">Maks %.1f&#176;C &middot; %s %02d:00</text>\n", bx + 80, peak_val, peak_city, peak_h
            }

            print "</svg></div>"

            print "<div class=\"chart-legend\">"
            for (ci = 1; ci <= 3; ci++) {
                c = cities[ci]
                if (c in c_cnt) {
                    printf "  <span class=\"legend-item\"><span class=\"legend-swatch\" style=\"background:%s;\"></span><strong>%s</strong> <span class=\"legend-meta\">min %.1f&deg;C &middot; maks %.1f&deg;C (%02d:00)</span></span>\n", col[ci], c, c_min[c], c_max[c], c_max_h[c]
                }
            }
            print "</div>"
        }
    ' "$HOURLY_CSV" > "$HOURLY_TEMP_TMP"
else
    printf '%s\n' '<div class="chart-empty">Menunggu data 24 jam dari hourly_weather_latest.csv...</div>' > "$HOURLY_TEMP_TMP"
fi

# ------------------------------------------------------------------------------
# 3. SVG 2: Grafik Kelembapan Relatif 24 Jam (% RH) — Ringkas 460x200
# ------------------------------------------------------------------------------
HOURLY_HUM_TMP="${WWW_DIR}/hourly_hum${TMP_SUFFIX}"
TMP_FILES+=("$HOURLY_HUM_TMP")

if [[ -s "$HOURLY_CSV" ]]; then
    awk -F',' '
        function is_num(v) { return (v ~ /^-?[0-9]+(\.[0-9]+)?$/) }
        BEGIN {
            cities[1] = "Mojokerto"; col[1] = "#d95f02"
            cities[2] = "Jakarta";   col[2] = "#1d4ed8"
            cities[3] = "Bengkulu";  col[3] = "#0f766e"
            g_cnt = 0
            max_pts_city = 0
        }
        NR == 1 { next }
        {
            sub(/\r$/, "")
            dt = $1; c = $2; hv = $4
            if (!is_num(hv)) next
            if (split(dt, p, "T") < 2) next
            split(p[2], hm, ":")
            h = hm[1] + 0
            if (h < 0 || h > 23) next
            v = hv + 0
            if (!((c, h) in has)) {
                c_pts[c]++
                if (c_pts[c] > max_pts_city) max_pts_city = c_pts[c]
            }
            hum[c, h] = v
            has[c, h] = 1
            if (!(c in c_cnt) || v < c_min[c]) c_min[c] = v
            if (!(c in c_cnt) || v > c_max[c]) c_max[c] = v
            c_cnt[c]++
            if (g_cnt == 0 || v < g_min) g_min = v
            if (g_cnt == 0 || v > g_max) g_max = v
            g_cnt++
        }
        END {
            if (g_cnt == 0 || max_pts_city < 2) {
                print "<div class=\"chart-empty\">Menunggu data kelembapan 24 jam (hourly_weather_latest.csv)...</div>"
                exit
            }

            ymin = int((g_min - 5) / 10) * 10
            if (ymin < 0) ymin = 0
            ymax = 100
            if (ymax - ymin < 20) ymin = ymax - 20

            w = 460; ht = 200
            left = 40; right = 446; top = 14; bottom = 166
            pw = right - left
            ph = bottom - top

            day_x1 = left + (6 / 23.0) * pw
            day_x2 = left + (18 / 23.0) * pw

            print "<div class=\"chart-svg-wrap chart-svg-half\">"
            printf "<svg width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\" role=\"img\" aria-label=\"Grafik kelembapan relatif 24 jam\">\n", w, ht, w, ht
            printf "  <rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\" fill=\"#f8fafc\" stroke=\"#d8e0e8\" stroke-width=\"1\"/>\n", left, top, pw, ph
            printf "  <rect x=\"%.1f\" y=\"%d\" width=\"%.1f\" height=\"%d\" fill=\"#f0f9ff\"/>\n", day_x1, top + 1, day_x2 - day_x1, ph - 2

            for (k = 0; k <= 4; k++) {
                yv = ymin + (ymax - ymin) * (k / 4.0)
                yy = bottom - (k / 4.0) * ph
                if (k > 0 && k < 4) {
                    printf "  <line x1=\"%d\" y1=\"%.1f\" x2=\"%d\" y2=\"%.1f\" stroke=\"#e2e8f0\" stroke-width=\"1\" stroke-dasharray=\"3,3\"/>\n", left, yy, right, yy
                }
                printf "  <text x=\"%d\" y=\"%.1f\" text-anchor=\"end\" font-family=\"monospace\" font-size=\"10\" fill=\"#64748b\">%.0f%%</text>\n", left - 6, yy + 3.5, yv
            }

            ticks[1] = 0; ticks[2] = 6; ticks[3] = 12; ticks[4] = 18; ticks[5] = 23
            for (ti = 1; ti <= 5; ti++) {
                hh = ticks[ti]
                xx = left + (hh / 23.0) * pw
                if (hh > 0 && hh < 23) {
                    printf "  <line x1=\"%.1f\" y1=\"%d\" x2=\"%.1f\" y2=\"%d\" stroke=\"#e8eef4\" stroke-width=\"1\"/>\n", xx, top, xx, bottom
                }
                printf "  <text x=\"%.1f\" y=\"%d\" text-anchor=\"middle\" font-family=\"monospace\" font-size=\"10\" fill=\"#64748b\">%02d:00</text>\n", xx, bottom + 18, hh
            }

            for (ci = 1; ci <= 3; ci++) {
                c = cities[ci]
                pts = ""
                for (h = 0; h <= 23; h++) {
                    if ((c, h) in has) {
                        xx = left + (h / 23.0) * pw
                        yy = bottom - ((hum[c, h] - ymin) / (ymax - ymin)) * ph
                        pstr = sprintf("%.1f,%.1f", xx, yy)
                        pts = (pts == "") ? pstr : (pts " " pstr)
                    }
                }
                if (pts != "") {
                    printf "  <polyline fill=\"none\" stroke=\"%s\" stroke-width=\"2\" stroke-linejoin=\"round\" stroke-linecap=\"round\" points=\"%s\"/>\n", col[ci], pts
                    for (h = 0; h <= 23; h++) {
                        if ((c, h) in has && (h % 6 == 0 || h == 23)) {
                            dx = left + (h / 23.0) * pw
                            dy = bottom - ((hum[c, h] - ymin) / (ymax - ymin)) * ph
                            printf "  <circle cx=\"%.1f\" cy=\"%.1f\" r=\"2.5\" fill=\"#ffffff\" stroke=\"%s\" stroke-width=\"1.6\"/>\n", dx, dy, col[ci]
                        }
                    }
                }
            }

            print "</svg></div>"
            print "<div class=\"chart-legend\">"
            for (ci = 1; ci <= 3; ci++) {
                c = cities[ci]
                if (c in c_cnt) {
                    printf "  <span class=\"legend-item\"><span class=\"legend-swatch\" style=\"background:%s;\"></span><strong>%s</strong> <span class=\"legend-meta\">%.0f&ndash;%.0f%%</span></span>\n", col[ci], c, c_min[c], c_max[c]
                }
            }
            print "</div>"
        }
    ' "$HOURLY_CSV" > "$HOURLY_HUM_TMP"
else
    printf '%s\n' '<div class="chart-empty">Menunggu data kelembapan 24 jam...</div>' > "$HOURLY_HUM_TMP"
fi

# ------------------------------------------------------------------------------
# 4. SVG 3: Grafik Kolom Partikulat PM2.5 vs PM10 + Garis Acuan WHO (460x200)
# ------------------------------------------------------------------------------
PM_CHART_TMP="${WWW_DIR}/pm_chart${TMP_SUFFIX}"
TMP_FILES+=("$PM_CHART_TMP")

if [[ -s "$CURR_CSV" ]]; then
    awk -F',' '
        function is_num(v) { return (v ~ /^-?[0-9]+(\.[0-9]+)?$/) }
        BEGIN { n = 0; vmax = 50 }
        NR == 1 { next }
        { sub(/\r$/, "") }
        NF >= 11 {
            n++
            city[n] = $2
            p25[n] = is_num($8) ? ($8 + 0) : 0
            p10[n] = is_num($9) ? ($9 + 0) : 0
            if (p25[n] > vmax) vmax = p25[n]
            if (p10[n] > vmax) vmax = p10[n]
        }
        END {
            if (n == 0) {
                print "<div class=\"chart-empty\">Menunggu data partikulat dari current_env_latest.csv...</div>"
                exit
            }

            # Bulatkan skala Y ke kelipatan 20 di atas nilai maks
            ymax = (int((vmax * 1.18) / 20) + 1) * 20
            if (ymax < 60) ymax = 60

            w = 460; ht = 200
            left = 40; right = 446; top = 16; bottom = 166
            pw = right - left
            ph = bottom - top

            print "<div class=\"chart-svg-wrap chart-svg-half\">"
            printf "<svg width=\"%d\" height=\"%d\" viewBox=\"0 0 %d %d\" role=\"img\" aria-label=\"Grafik perbandingan PM2.5 dan PM10 antar kota\">\n", w, ht, w, ht
            printf "  <rect x=\"%d\" y=\"%d\" width=\"%d\" height=\"%d\" fill=\"#f8fafc\" stroke=\"#d8e0e8\" stroke-width=\"1\"/>\n", left, top, pw, ph

            for (k = 0; k <= 4; k++) {
                yv = ymax * (k / 4.0)
                yy = bottom - (k / 4.0) * ph
                if (k > 0 && k < 4) {
                    printf "  <line x1=\"%d\" y1=\"%.1f\" x2=\"%d\" y2=\"%.1f\" stroke=\"#e2e8f0\" stroke-width=\"1\" stroke-dasharray=\"3,3\"/>\n", left, yy, right, yy
                }
                printf "  <text x=\"%d\" y=\"%.1f\" text-anchor=\"end\" font-family=\"monospace\" font-size=\"10\" fill=\"#64748b\">%.0f</text>\n", left - 6, yy + 3.5, yv
            }

            # Garis acuan WHO 24 jam (PM2.5 = 15 ug/m3) tanpa teks mengambang agar bebas tumpuk
            if (15 < ymax) {
                wy = bottom - (15.0 / ymax) * ph
                printf "  <line x1=\"%d\" y1=\"%.1f\" x2=\"%d\" y2=\"%.1f\" stroke=\"#dc2626\" stroke-width=\"1.2\" stroke-dasharray=\"4,3\"/>\n", left, wy, right, wy
            }

            slot = pw / n
            bw = 30
            gap = 8
            for (i = 1; i <= n; i++) {
                cx = left + (i - 0.5) * slot
                x1 = cx - bw - (gap / 2.0)
                x2 = cx + (gap / 2.0)

                h1 = (p25[i] / ymax) * ph
                if (h1 < 2 && p25[i] > 0) h1 = 2
                y1 = bottom - h1

                h2 = (p10[i] / ymax) * ph
                if (h2 < 2 && p10[i] > 0) h2 = 2
                y2 = bottom - h2

                printf "  <rect x=\"%.1f\" y=\"%.1f\" width=\"%d\" height=\"%.1f\" rx=\"2\" fill=\"#0f2942\"/>\n", x1, y1, bw, h1
                printf "  <text x=\"%.1f\" y=\"%.1f\" text-anchor=\"middle\" font-family=\"monospace\" font-size=\"9.5\" font-weight=\"700\" fill=\"#0f2942\">%.1f</text>\n", x1 + bw / 2.0, y1 - 4, p25[i]

                printf "  <rect x=\"%.1f\" y=\"%.1f\" width=\"%d\" height=\"%.1f\" rx=\"2\" fill=\"#0284c7\"/>\n", x2, y2, bw, h2
                printf "  <text x=\"%.1f\" y=\"%.1f\" text-anchor=\"middle\" font-family=\"monospace\" font-size=\"9.5\" font-weight=\"700\" fill=\"#0369a1\">%.1f</text>\n", x2 + bw / 2.0, y2 - 4, p10[i]

                printf "  <text x=\"%.1f\" y=\"%d\" text-anchor=\"middle\" font-family=\"sans-serif\" font-size=\"11\" font-weight=\"700\" fill=\"#1e293b\">%s</text>\n", cx, bottom + 19, city[i]
            }

            print "</svg></div>"
            print "<div class=\"chart-legend\">"
            print "  <span class=\"legend-item\"><span class=\"legend-box\" style=\"background:#0f2942;\"></span><strong>PM2.5</strong> <span class=\"legend-meta\">halus (&micro;g/m&sup3;)</span></span>"
            print "  <span class=\"legend-item\"><span class=\"legend-box\" style=\"background:#0284c7;\"></span><strong>PM10</strong> <span class=\"legend-meta\">kasar (&micro;g/m&sup3;)</span></span>"
            print "  <span class=\"legend-item\"><span class=\"legend-dash\"></span><strong>WHO 24j</strong> <span class=\"legend-meta\">PM2.5 &le; 15</span></span>"
            print "</div>"
        }
    ' "$CURR_CSV" > "$PM_CHART_TMP"
else
    printf '%s\n' '<div class="chart-empty">Menunggu data partikulat...</div>' > "$PM_CHART_TMP"
fi

# ------------------------------------------------------------------------------
# 5. Kartu 3 Kota (dengan Spektrum AQI 5 Zona + Ikon Mikro 14px) & Bar AQI
# ------------------------------------------------------------------------------
CITY_CARDS_TMP="${WWW_DIR}/city_cards${TMP_SUFFIX}"
AQI_BARS_TMP="${WWW_DIR}/aqi_bars${TMP_SUFFIX}"
TMP_FILES+=("$CITY_CARDS_TMP" "$AQI_BARS_TMP")

: > "$CITY_CARDS_TMP"
: > "$AQI_BARS_TMP"

if [[ -s "$CURR_CSV" ]]; then
    awk -F',' -v f_cards="$CITY_CARDS_TMP" -v f_aqi="$AQI_BARS_TMP" '
        function clamp(v, lo, hi) {
            if (v !~ /^-?[0-9]+(\.[0-9]+)?$/) return lo
            n = v + 0
            if (n < lo) return lo
            if (n > hi) return hi
            return n
        }
        function aqi_cls(cat) {
            if (cat == "Baik")                 return "aqi-baik"
            if (cat == "Sedang")               return "aqi-sedang"
            if (cat == "Tidak Sehat Sensitif") return "aqi-sensitif"
            if (cat == "Tidak Sehat")          return "aqi-tidak-sehat"
            if (cat == "Sangat Tidak Sehat")   return "aqi-sangat"
            return "aqi-unknown"
        }
        function aqi_hex(v) {
            if (v !~ /^[0-9]+(\.[0-9]+)?$/) return "#64748b"
            a = v + 0
            if (a <= 50)  return "#15803d"
            if (a <= 100) return "#ca8a04"
            if (a <= 150) return "#ea580c"
            if (a <= 200) return "#dc2626"
            return "#7c3aed"
        }
        function city_cls(c) {
            if (c == "Mojokerto") return "city-mojokerto"
            if (c == "Jakarta")   return "city-jakarta"
            if (c == "Bengkulu")  return "city-bengkulu"
            return ""
        }
        function city_hex(c) {
            if (c == "Mojokerto") return "#d95f02"
            if (c == "Jakarta")   return "#1d4ed8"
            if (c == "Bengkulu")  return "#0f766e"
            return "#475569"
        }
        function city_coord(c) {
            if (c == "Mojokerto") return "-7.4722&deg;, 112.4336&deg;"
            if (c == "Jakarta")   return "-6.2088&deg;, 106.8456&deg;"
            if (c == "Bengkulu")  return "-3.7928&deg;, 102.2608&deg;"
            return "WIB (UTC+7)"
        }
        NR == 1 { next }
        { sub(/\r$/, "") }
        NF >= 11 {
            city = $2; reg = $3; temp = $4; hum = $5; prec = $6; wind = $7
            pm25 = $8; pm10 = $9; aqi = $10; cat = $11

            ccls = city_cls(city)
            chex = city_hex(city)
            acls = aqi_cls(cat)
            ahex = aqi_hex(aqi)
            coord = city_coord(city)

            aw = clamp((aqi + 0) / 300.0 * 100.0, 0.0, 100.0)
            pin = clamp((aqi + 0) / 300.0 * 100.0, 2.0, 98.0)

            printf "<article class=\"city-card %s\">\n", ccls >> f_cards
            printf "  <div class=\"city-head\">\n" >> f_cards
            printf "    <div><h3 class=\"city-name\">%s</h3><p class=\"city-region\">%s</p><span class=\"city-coord\">%s</span></div>\n", city, reg, coord >> f_cards
            printf "    <span class=\"aqi-badge %s\">%s</span>\n", acls, cat >> f_cards
            printf "  </div>\n" >> f_cards
            printf "  <div class=\"city-primary\">\n" >> f_cards
            printf "    <div class=\"city-temp\">%s<small>&deg;C</small></div>\n", temp >> f_cards
            printf "    <div class=\"city-aqi-box\"><span class=\"city-aqi-lbl\">US AQI</span><span class=\"city-aqi-num\" style=\"color:%s;\">%s</span></div>\n", ahex, aqi >> f_cards
            printf "  </div>\n" >> f_cards
            printf "  <div class=\"aqi-spec-wrap\">\n" >> f_cards
            printf "    <div class=\"aqi-spec-track\" title=\"Posisi US AQI %s pada skala 0-300\">\n", aqi >> f_cards
            printf "      <span class=\"sp-z1\"></span><span class=\"sp-z2\"></span><span class=\"sp-z3\"></span><span class=\"sp-z4\"></span><span class=\"sp-z5\"></span>\n" >> f_cards
            printf "      <span class=\"aqi-spec-pin\" style=\"left:%.1f%%;\"></span>\n", pin >> f_cards
            printf "    </div>\n" >> f_cards
            printf "    <div class=\"aqi-spec-scale\"><span>0</span><span>50</span><span>100</span><span>150</span><span>200</span><span>300</span></div>\n" >> f_cards
            printf "  </div>\n" >> f_cards
            printf "  <div class=\"city-metrics\">\n" >> f_cards
            printf "    <div class=\"metric-cell\"><svg class=\"m-ico\" width=\"14\" height=\"14\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" aria-hidden=\"true\"><path d=\"M12 2.69l5.66 5.66a8 8 0 1 1-11.31 0z\"/></svg><div><span class=\"metric-lbl\">Kelembapan</span><span class=\"metric-val\">%s%%</span></div></div>\n", hum >> f_cards
            printf "    <div class=\"metric-cell\"><svg class=\"m-ico\" width=\"14\" height=\"14\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" aria-hidden=\"true\"><path d=\"M20 16.2A4.5 4.5 0 0 0 17.5 8h-1.8A7 7 0 1 0 4 14.9\"/><path d=\"M8 19v2M12 17v4M16 19v2\"/></svg><div><span class=\"metric-lbl\">Curah Hujan</span><span class=\"metric-val\">%s mm</span></div></div>\n", prec >> f_cards
            printf "    <div class=\"metric-cell\"><svg class=\"m-ico\" width=\"14\" height=\"14\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" aria-hidden=\"true\"><path d=\"M9.59 4.59A2 2 0 1 1 11 8H2m10.59 11.41A2 2 0 1 0 14 16H2m15.73-8.27A2.5 2.5 0 1 1 19.5 12H2\"/></svg><div><span class=\"metric-lbl\">Angin</span><span class=\"metric-val\">%s km/j</span></div></div>\n", wind >> f_cards
            printf "    <div class=\"metric-cell\"><svg class=\"m-ico\" width=\"14\" height=\"14\" viewBox=\"0 0 24 24\" fill=\"none\" stroke=\"currentColor\" stroke-width=\"2\" aria-hidden=\"true\"><circle cx=\"7\" cy=\"12\" r=\"2\"/><circle cx=\"15\" cy=\"8\" r=\"2.5\"/><circle cx=\"16\" cy=\"17\" r=\"2\"/></svg><div><span class=\"metric-lbl\">PM2.5 / PM10</span><span class=\"metric-val\">%s / %s</span></div></div>\n", pm25, pm10 >> f_cards
            printf "  </div>\n" >> f_cards
            printf "</article>\n" >> f_cards

            printf "<div class=\"bar-row\">\n" >> f_aqi
            printf "  <div class=\"bar-top\"><span class=\"bar-name\"><span class=\"legend-dot\" style=\"background:%s;\"></span>%s</span><span class=\"bar-val\">%s (%s)</span></div>\n", chex, city, aqi, cat >> f_aqi
            printf "  <div class=\"bar-track\"><div class=\"bar-fill\" style=\"width:%.1f%%; background:%s;\"></div><span class=\"bar-threshold\" title=\"Ambang Tidak Sehat 150\"></span></div>\n", aw, ahex >> f_aqi
            printf "</div>\n" >> f_aqi
        }
    ' "$CURR_CSV"
fi

if [[ ! -s "$CITY_CARDS_TMP" ]]; then
    printf '%s\n' '<article class="city-card"><p>Menunggu data dari current_env_latest.csv...</p></article>' > "$CITY_CARDS_TMP"
    printf '%s\n' '<p class="section-note">Menunggu data AQI...</p>' > "$AQI_BARS_TMP"
fi

# ------------------------------------------------------------------------------
# 6. Plot Rentang Suhu Harian (Min - Rata2 - Maks) & Baris Tabel Statistik
# ------------------------------------------------------------------------------
TEMP_RANGE_TMP="${WWW_DIR}/temp_range${TMP_SUFFIX}"
STATS_ROWS_TMP="${WWW_DIR}/stats_rows${TMP_SUFFIX}"
TMP_FILES+=("$TEMP_RANGE_TMP" "$STATS_ROWS_TMP")

: > "$TEMP_RANGE_TMP"
: > "$STATS_ROWS_TMP"

if [[ -s "$STATS_CSV" ]]; then
    awk -F',' -v f_rng="$TEMP_RANGE_TMP" -v f_tbl="$STATS_ROWS_TMP" '
        function clamp(v, lo, hi) {
            if (v !~ /^-?[0-9]+(\.[0-9]+)?$/) return lo
            n = v + 0
            if (n < lo) return lo
            if (n > hi) return hi
            return n
        }
        function city_hex(c) {
            if (c == "Mojokerto") return "#d95f02"
            if (c == "Jakarta")   return "#1d4ed8"
            if (c == "Bengkulu")  return "#0f766e"
            return "#475569"
        }
        function aqi_cls(cat) {
            if (cat == "Baik")                 return "aqi-baik"
            if (cat == "Sedang")               return "aqi-sedang"
            if (cat == "Tidak Sehat Sensitif") return "aqi-sensitif"
            if (cat == "Tidak Sehat")          return "aqi-tidak-sehat"
            if (cat == "Sangat Tidak Sehat")   return "aqi-sangat"
            return "aqi-unknown"
        }
        NR == 1 { next }
        { sub(/\r$/, "") }
        NF >= 10 {
            city = $2; tmin = $3; tmax = $4; tavg = $5
            chex = city_hex(city)

            # Skala bersama 15..40 C (rentang 25 C)
            left_pct = clamp(((tmin + 0) - 15.0) / 25.0 * 100.0, 0.0, 100.0)
            right_pct = clamp(((tmax + 0) - 15.0) / 25.0 * 100.0, 0.0, 100.0)
            width_pct = right_pct - left_pct
            if (width_pct < 2.0) width_pct = 2.0
            avg_pct = clamp(((tavg + 0) - 15.0) / 25.0 * 100.0, 1.0, 99.0)

            printf "<div class=\"bar-row\">\n" >> f_rng
            printf "  <div class=\"bar-top\"><span class=\"bar-name\"><span class=\"legend-dot\" style=\"background:%s;\"></span>%s</span><span class=\"bar-val\">%s&deg; &mdash; <strong>%s&deg;</strong> &mdash; %s&deg;C</span></div>\n", chex, city, tmin, tavg, tmax >> f_rng
            printf "  <div class=\"range-track\" title=\"Min %s C, Rata2 %s C, Maks %s C\"><div class=\"range-span\" style=\"left:%.1f%%; width:%.1f%%; background:%s;\"></div><span class=\"range-avg-dot\" style=\"left:%.1f%%;\"></span></div>\n", tmin, tavg, tmax, left_pct, width_pct, chex, avg_pct >> f_rng
            printf "</div>\n" >> f_rng

            printf "<tr><td class=\"mono\">%s</td><td><span class=\"tbl-city\"><span class=\"legend-dot\" style=\"background:%s;\"></span>%s</span></td><td class=\"num\">%s</td><td class=\"num\">%s</td><td class=\"num\"><strong>%s</strong></td><td class=\"num\">%s%%</td><td class=\"num\">%s km/j</td><td class=\"num\">%s</td><td class=\"num\"><strong>%s</strong></td><td><span class=\"aqi-badge %s\">%s</span></td></tr>\n",
                $1, chex, city, tmin, tmax, tavg, $6, $7, $8, $9, aqi_cls($10), $10 >> f_tbl
        }
    ' "$STATS_CSV"
fi

if [[ ! -s "$TEMP_RANGE_TMP" ]]; then
    printf '%s\n' '<p class="section-note">Menunggu data rentang suhu dari stats_summary.csv...</p>' > "$TEMP_RANGE_TMP"
fi

if [[ ! -s "$STATS_ROWS_TMP" ]]; then
    printf '%s\n' '<tr><td colspan="10">Menunggu data dari stats_summary.csv...</td></tr>' > "$STATS_ROWS_TMP"
fi

# ------------------------------------------------------------------------------
# 7. Render Atomik Template HTML (Bash Parameter Expansion — Anti-Bug sed!)
# ------------------------------------------------------------------------------
LAST_UPDATED_E="$(html_escape "$LAST_UPDATED")"
HOTTEST_CITY_E="$(html_escape "$HOTTEST_CITY")"
COOLEST_CITY_E="$(html_escape "$COOLEST_CITY")"
HIGHEST_AQI_CITY_E="$(html_escape "$HIGHEST_AQI_CITY")"
CLEANEST_AQI_CITY_E="$(html_escape "$CLEANEST_AQI_CITY")"
ALERT_MESSAGE_E="$(html_escape "$ALERT_MESSAGE")"
WEB_TOP_IP_E="$(html_escape "$WEB_TOP_IP")"
WEB_TOP_PATH_E="$(html_escape "$WEB_TOP_PATH")"
LAST_RUN_TIME_E="$(html_escape "$LAST_RUN_TIME")"
LAST_BACKUP_FILE_E="$(html_escape "$LAST_BACKUP_FILE")"

INDEX_OUT="${WWW_DIR}/index.html"
INDEX_TMP="${INDEX_OUT}${TMP_SUFFIX}"
TMP_FILES+=("$INDEX_TMP")

: > "$INDEX_TMP"

while IFS= read -r line || [[ -n "$line" ]]; do
    trimmed="${line#"${line%%[![:space:]]*}"}"
    trimmed="${trimmed%"${trimmed##*[![:space:]]}"}"

    case "$trimmed" in
        "<!--HOURLY_TEMP_SVG-->")
            cat "$HOURLY_TEMP_TMP" >> "$INDEX_TMP"
            continue
            ;;
        "<!--HOURLY_HUM_SVG-->")
            cat "$HOURLY_HUM_TMP" >> "$INDEX_TMP"
            continue
            ;;
        "<!--PM_CHART_SVG-->")
            cat "$PM_CHART_TMP" >> "$INDEX_TMP"
            continue
            ;;
        "<!--CITY_CARDS-->")
            cat "$CITY_CARDS_TMP" >> "$INDEX_TMP"
            continue
            ;;
        "<!--TEMP_RANGE_BARS-->")
            cat "$TEMP_RANGE_TMP" >> "$INDEX_TMP"
            continue
            ;;
        "<!--AQI_BARS-->")
            cat "$AQI_BARS_TMP" >> "$INDEX_TMP"
            continue
            ;;
        "<!--STATS_ROWS-->")
            cat "$STATS_ROWS_TMP" >> "$INDEX_TMP"
            continue
            ;;
    esac

    line="${line//\{\{LAST_UPDATED\}\}/$LAST_UPDATED_E}"
    line="${line//\{\{DQ_STATUS\}\}/$DQ_STATUS}"
    line="${line//\{\{DQ_CLASS\}\}/$DQ_CLASS}"
    line="${line//\{\{DQ_ROWS_VALID\}\}/$DQ_ROWS_VALID}"
    line="${line//\{\{HISTORY_RECORDS_TODAY\}\}/$HISTORY_RECORDS_TODAY}"
    line="${line//\{\{ALERT_CLASS\}\}/$ALERT_CLASS}"
    line="${line//\{\{ALERT_LEVEL\}\}/$ALERT_LEVEL}"
    line="${line//\{\{ALERT_MESSAGE\}\}/$ALERT_MESSAGE_E}"
    line="${line//\{\{HOTTEST_CITY\}\}/$HOTTEST_CITY_E}"
    line="${line//\{\{HOTTEST_TEMP\}\}/$HOTTEST_TEMP}"
    line="${line//\{\{COOLEST_CITY\}\}/$COOLEST_CITY_E}"
    line="${line//\{\{COOLEST_TEMP\}\}/$COOLEST_TEMP}"
    line="${line//\{\{AVG_TEMP_ALL\}\}/$AVG_TEMP_ALL}"
    line="${line//\{\{HIGHEST_AQI_CITY\}\}/$HIGHEST_AQI_CITY_E}"
    line="${line//\{\{HIGHEST_AQI\}\}/$HIGHEST_AQI}"
    line="${line//\{\{CLEANEST_AQI_CITY\}\}/$CLEANEST_AQI_CITY_E}"
    line="${line//\{\{CLEANEST_AQI\}\}/$CLEANEST_AQI}"
    line="${line//\{\{WEB_TOTAL_REQ\}\}/$WEB_TOTAL_REQ}"
    line="${line//\{\{WEB_STATUS_2XX\}\}/$WEB_STATUS_2XX}"
    line="${line//\{\{WEB_STATUS_4XX\}\}/$WEB_STATUS_4XX}"
    line="${line//\{\{WEB_STATUS_5XX\}\}/$WEB_STATUS_5XX}"
    line="${line//\{\{WEB_UNIQUE_IPS\}\}/$WEB_UNIQUE_IPS}"
    line="${line//\{\{WEB_TOP_IP\}\}/$WEB_TOP_IP_E}"
    line="${line//\{\{WEB_TOP_PATH\}\}/$WEB_TOP_PATH_E}"
    line="${line//\{\{WEB_2XX_PCT\}\}/$WEB_2XX_PCT}"
    line="${line//\{\{WEB_4XX_PCT\}\}/$WEB_4XX_PCT}"
    line="${line//\{\{WEB_5XX_PCT\}\}/$WEB_5XX_PCT}"
    line="${line//\{\{WEB_EMPTY_PCT\}\}/$WEB_EMPTY_PCT}"
    line="${line//\{\{LAST_RUN_TIME\}\}/$LAST_RUN_TIME_E}"
    line="${line//\{\{PIPELINE_STATUS\}\}/$PIPELINE_STATUS}"
    line="${line//\{\{PIPELINE_STATUS_CLASS\}\}/$PIPELINE_STATUS_CLASS}"
    line="${line//\{\{PIPELINE_DURATION_SEC\}\}/$PIPELINE_DURATION_SEC}"
    line="${line//\{\{CPU_USAGE_PCT\}\}/$CPU_USAGE_PCT}"
    line="${line//\{\{CPU_BAR_W\}\}/$CPU_BAR_W}"
    line="${line//\{\{CPU_BAR_CLASS\}\}/$CPU_BAR_CLASS}"
    line="${line//\{\{RAM_USED_MB\}\}/$RAM_USED_MB}"
    line="${line//\{\{RAM_TOTAL_MB\}\}/$RAM_TOTAL_MB}"
    line="${line//\{\{RAM_USAGE_PCT\}\}/$RAM_USAGE_PCT}"
    line="${line//\{\{RAM_BAR_W\}\}/$RAM_BAR_W}"
    line="${line//\{\{RAM_BAR_CLASS\}\}/$RAM_BAR_CLASS}"
    line="${line//\{\{DISK_USAGE_PCT\}\}/$DISK_USAGE_PCT}"
    line="${line//\{\{DISK_BAR_W\}\}/$DISK_BAR_W}"
    line="${line//\{\{DISK_BAR_CLASS\}\}/$DISK_BAR_CLASS}"
    line="${line//\{\{LAST_BACKUP_FILE\}\}/$LAST_BACKUP_FILE_E}"

    printf '%s\n' "$line" >> "$INDEX_TMP"
done < "$TEMPLATE_FILE"

chmod 644 "$INDEX_TMP"
mv -f "$INDEX_TMP" "$INDEX_OUT"

# ------------------------------------------------------------------------------
# 8. Salin style.css & 5 CSV Bersih ke /var/www/nusantara-portal/downloads/
# ------------------------------------------------------------------------------
if [[ -r "$CSS_SRC" ]]; then
    CSS_TMP="${WWW_DIR}/style.css${TMP_SUFFIX}"
    TMP_FILES+=("$CSS_TMP")
    cp "$CSS_SRC" "$CSS_TMP"
    chmod 644 "$CSS_TMP"
    mv -f "$CSS_TMP" "${WWW_DIR}/style.css"
fi

CSV_COPIED=0
for csv_file in "$CURR_CSV" "$HOURLY_CSV" "$STATS_CSV" "$HIST_CSV" "$APACHE_CSV"; do
    if [[ -r "$csv_file" ]]; then
        base_name="$(basename "$csv_file")"
        dl_tmp="${DL_DIR}/${base_name}${TMP_SUFFIX}"
        TMP_FILES+=("$dl_tmp")
        cp "$csv_file" "$dl_tmp"
        chmod 644 "$dl_tmp"
        mv -f "$dl_tmp" "${DL_DIR}/${base_name}"
        CSV_COPIED=$((CSV_COPIED + 1))
    fi
done

printf '[%s WIB] [INFO] Portal web v2 berhasil dirender ke %s (%d/5 CSV disalin ke %s).\n' \
    "$(date '+%Y-%m-%d %H:%M:%S')" "$INDEX_OUT" "$CSV_COPIED" "$DL_DIR"
