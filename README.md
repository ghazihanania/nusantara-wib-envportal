# Nusantara-WIB EnvPortal

**End-to-End Automated Native Linux Data Pipeline & Self-Hosted Environmental Monitoring Portal**

![OS](https://img.shields.io/badge/OS-Debian%20Linux-A81D33?logo=debian&logoColor=white)
![Stack](https://img.shields.io/badge/Stack-100%25%20Native%20Bash%20%7C%20jq%20%7C%20awk-1E293B)
![Web Server](https://img.shields.io/badge/Apache2-Port%208080%20Isolated-0F2942?logo=apache&logoColor=white)
![CI/CD](https://img.shields.io/badge/CI%2FCD-Git%20Hooks%20Auto--Deploy-0284C7?logo=git&logoColor=white)
![Frontend](https://img.shields.io/badge/Portal-Pure%20HTML%2FCSS%20%2B%20Inline%20SVG%20(Zero%20JS)-15803D)

> **Mini Project Mata Kuliah:** Workshop Sistem Operasi dan Jaringan (WSOJ)  
> **Program Studi:** Sains Data Terapan — Politeknik Elektronika Negeri Surabaya (PENS)  
> **Dosen Pengampu:** Yesta Medya Mahardhika, S.Tr.Kom., M.T.

---

## Ringkasan Proyek

**Nusantara-WIB EnvPortal** adalah sistem *automated data pipeline* dan *self-hosted data portal* yang dibangun **100% menggunakan perangkat native Linux** (Bash, `curl`, `jq`, `awk`, `sed`, `grep`, `sort`, `uniq`, `cron`, `flock`, `rsync`, Apache2, dan Git Hooks — tanpa Python, tanpa Airflow, dan tanpa JavaScript/CDN eksternal).

Sistem ini secara otomatis menarik data cuaca serta kualitas udara real-time dari **3 wilayah lintas pulau berkarakteristik geografis kontras dalam zona waktu WIB (UTC+7)**, menggabungkannya dengan analisis trafik `access.log` Apache dan telemetri resource server Debian, lalu memublikasikannya ke portal web statis pada port terisolasi **`http://localhost:8080`** lengkap dengan 5 dataset CSV bersih siap unduh.

### Studi Kasus: 3 Tipologi Geografis Kontras (Zona WIB)

| Indeks | Kota | Koordinat (`lat, lon`) | Tipologi Wilayah |
| :---: | :--- | :--- | :--- |
| `0` | **Mojokerto** | `-7.4722, 112.4336` | Pedalaman Jawa Timur |
| `1` | **Jakarta** | `-6.2088, 106.8456` | Megapolitan Pesisir Utara |
| `2` | **Bengkulu** | `-3.7928, 102.2608` | Pesisir Barat Sumatra |

**Sumber Data:**
- **Eksternal (Open-Meteo API):** Cuaca terkini & per jam 24 jam (`temperature_2m`, `relative_humidity_2m`, `precipitation`, `wind_speed_10m`) serta kualitas udara (`pm2_5`, `pm10`, `us_aqi`).
- **Internal (Server Debian):** Log akses web server (`/var/log/apache2/access.log`) dan metrik sistem host (CPU, RAM, Disk `/`, serta status backup).

---

## Arsitektur Sistem & Alur Data

```mermaid
flowchart TD
    EXT["Open-Meteo Weather & Air Quality API (Mojokerto, Jakarta, Bengkulu)"]
    LOC["Apache Web Server :8080 (/var/log/apache2/access.log)"]

    CRON["Cron Non-Root (*/15 menit) - run_pipeline.sh + flock"]
    NET["1. check_network.sh (DNS, ICMP non-fatal, HTTP 200)"]
    FAIL["Log FAILED_NETWORK & STOP Aman (Data & Web Lama Utuh)"]

    ING["2. ingest.sh - Bronze Layer (data/raw/YYYY/MM/DD/)"]
    TRF["3. transform.sh - Silver & Gold (DQ Gate, History, Auto-Alert)"]
    MON["4. monitor_resource.sh - CPU, RAM, Disk & Status Backup"]
    WEB["5. generate_web.sh - Portal HTML/CSS/SVG (/var/www/nusantara-portal)"]

    BKP["Cron Backup (0 * * * *) - backup.sh (.tar.gz + sha256sum + Rotasi)"]
    GIT["Git Push deploy main - post-receive (bash -n, rsync, render, HTTP 200)"]

    CRON --> NET
    NET -->|Gagal| FAIL
    NET -->|OK| ING
    EXT --> ING
    LOC --> ING
    ING --> TRF
    TRF --> MON
    MON --> WEB
    BKP -.->|Arsip /var/backups/| MON
    GIT -.->|Auto-Deploy Kode & Web| WEB
```

### 7 Pilar Arsitektur Produksi Native Linux

1. **Medallion Architecture Native Linux:** Memisahkan data secara terstruktur menjadi lapisan **Bronze** (`data/raw/YYYY/MM/DD/`), **Silver** (`data/processed/YYYY/MM/DD/`), dan **Gold** (`data/summary/`).
2. **Resilient Dual Ingestion:** Menggunakan `curl --retry 3 --retry-delay 2`, validasi struktur JSON (`jq empty` & panjang array 3 kota), penulisan atomik (`.tmp` + `mv`), serta pengambilan aman `access.log` (maks. 1.000 baris terakhir).
3. **Data Quality Gate, Idempotent History & Auto-Alert:** Validasi anti-`null` dan rentang wajar pada 75 baris/siklus (`3` current + `72` hourly → `PASS`/`WARN`), pencatatan historis anti-duplikat (`history_env.csv`), dan banner peringatan dini otomatis (`HIGH` jika `US AQI > 150`, `MODERATE` `101–150`, `NORMAL` `≤ 100`).
4. **Mutual Exclusion (`flock`):** Mengunci eksekusi cron melalui `/opt/nusantara-portal/logs/pipeline.lock` untuk mencegah *race condition* jika jadwal tumpang tindih saat jaringan lambat.
5. **Fault-Tolerant & Zero-Downtime:** Cek jaringan berlapis sebelum ingest; jika internet terputus, pipeline berhenti aman dengan status `FAILED_NETWORK` **tanpa menimpa CSV maupun halaman web terakhir**.
6. **Least-Privilege Security (Zero-Root Pipeline):** Cron, backup, dan Git Hook berjalan sebagai user biasa anggota grup `datateam` + `adm` (membaca `/var/log/apache2/access.log` tanpa `sudo`), hak akses ketat (`750`/`640`/`2775`), Apache VirtualHost terisolasi di port `8080` (`Options -Indexes`) tanpa mematikan site default port `80`, serta backup `.tar.gz` terverifikasi `sha256sum` dengan rotasi ganda (`> 7 hari` & maks. `10` arsip terbaru).
7. **2-Layer Git CI/CD Quality Gate + Smoke Test:** Validasi `bash -n` + batas ukuran file `< 2 MB` pada `pre-commit` (lokal), dilanjutkan ekstraksi staging `git archive` + `bash -n` + `rsync` aman (tidak menghapus `data/` & `downloads/`) + render ulang otomatis + *Post-Deploy Smoke Test* `HTTP 200` pada `post-receive` (server).

---

## Fitur Portal Web (`http://localhost:8080`)

Dibangun 100% menggunakan **HTML/CSS murni + Inline SVG** yang dirender langsung oleh Bash + `awk` (tetap tampil penuh saat offline dan proporsional pada layar VirtualBox 1024px):

- **Header Observatorium WIB:** Strip koordinat stasiun, emblem geometris, waktu pembaruan terakhir, badge `Data Quality: PASS/WARN`, dan jumlah entri historis hari ini.
- **Auto-Alert Banner & 5 Kartu KPI:** Peringatan kualitas udara otomatis + ringkasan suhu terpanas, tersejuk, rata-rata WIB, US AQI tertinggi, dan udara terbersih.
- **3 Kartu Kondisi Kota:** Menampilkan suhu aktual, US AQI, kategori warna, **spektrum AQI 5 zona + jarum posisi**, kelembapan, curah hujan, kecepatan angin, dan PM2.5/PM10.
- **3 Grafik SVG Kompak (Proporsional & Anti-Overflow):**
  - Kurva Tren Suhu 24 Jam (dengan area shading siang `06:00–18:00 WIB` & badge puncak otomatis).
  - Kurva Tren Kelembapan Relatif 24 Jam (`% RH`).
  - Grafik Kolom Perbandingan Partikulat **PM2.5 vs PM10** dilengkapi garis acuan WHO 24 jam (`15 µg/m³`).
- **Plot Rentang Suhu Harian & Bar Chart US AQI:** Visualisasi CSS murni untuk sebaran `Min — Rata2 — Maks` harian serta perbandingan AQI terhadap ambang Tidak Sehat (`150`).
- **Tabel Statistik Harian & Telemetri Server:** Tabel *zebra striping* (`stats_summary.csv`), panel trafik Apache (`Total`, `2xx/4xx/5xx`, `Unique IP`, `Top IP`, `Top Path`), dan panel kesehatan host Debian (progress bar CPU, RAM, Disk, durasi pipeline, dan nama backup terakhir).
- **Pita Alur Medallion & 5 Unduhan CSV Bersih:** Tautan unduh langsung ke `current_env_latest.csv`, `hourly_weather_latest.csv`, `stats_summary.csv`, `history_env_latest.csv`, dan `apache_traffic_latest.csv`.

---

## Struktur Repositori & Runtime Server

### Struktur Repositori Git (`14` File Inti)

```text
nusantara-wib-envportal/
├── .gitattributes                       # Memaksa akhiran baris Unix (LF) untuk *.sh, hooks/*, *.conf
├── .gitignore                           # Mengabaikan data/, logs/, *.log, *.lock, *.tar.gz, *.sha256, *.tmp
├── README.md
├── config/
│   ├── apache/
│   │   └── nusantara-portal.conf        # Apache VirtualHost Port 8080 (Options -Indexes)
│   └── cron/
│       └── crontab.example              # Jadwal cron non-root (pipeline */15 menit, backup tiap jam)
├── hooks/
│   ├── pre-commit                       # Quality Gate lokal: bash -n & ukuran file <= 2 MB
│   └── post-receive                     # Auto-deploy server: staging, bash -n, rsync, render, HTTP 200
├── scripts/
│   ├── pipeline/                        # Modul Data Engineer
│   │   ├── check_network.sh             # Cek DNS, ICMP (non-fatal), & HTTP 200 Open-Meteo
│   │   ├── ingest.sh                    # Ingest Bronze Layer (Open-Meteo JSON + Apache log)
│   │   └── transform.sh                 # Transformasi Silver/Gold, DQ Gate, History, & Auto-Alert
│   ├── sysadmin/                        # Modul SysAdmin
│   │   ├── setup_server.sh              # Provisioning paket, grup datateam/adm, direktori, Apache :8080
│   │   └── backup.sh                    # Arsip .tar.gz + sha256sum + rotasi (7 hari / maks 10 arsip)
│   └── devops/                          # Modul DevOps
│       ├── run_pipeline.sh              # Orkestrator pipeline + kunci flock anti race-condition
│       └── monitor_resource.sh          # Telemetri CPU, RAM, Disk, Backup & status eksekusi
└── web/                                 # Modul Web Portal
    ├── template.html                    # Template HTML statis (placeholder token & marker)
    ├── style.css                        # Stylesheet CSS murni (kontras tinggi, zero CDN/JS)
    └── generate_web.sh                  # Renderer atomik HTML + 3 grafik SVG + salin 5 CSV downloads/
```

### Direktori Runtime di Server Debian

| Path Runtime | Kepemilikan | Izin | Fungsi |
| :--- | :--- | :---: | :--- |
| `/opt/nusantara-portal/` | `<user>:datateam` | `2775` | Root runtime (script `750`, data `raw/processed/summary` `640`, logs `2775`/`640`) |
| `/var/www/nusantara-portal/` | `<user>:datateam` | `2775` | DocumentRoot Apache Port `8080` (`index.html`, `style.css`, `downloads/*.csv` berizin `644`) |
| `/var/backups/nusantara-portal/` | `<user>:datateam` | `750` | Penyimpanan arsip `backup_YYYY-MM-DD_HHMM.tar.gz` & `.sha256` (`640`) |
| `/srv/git/nusantara-portal.git/` | `<user>:datateam` | `2775` | Bare repository Git lokal pemicu hook `post-receive` auto-deploy |

---

## Panduan Instalasi & Integrasi (Debian Linux)

### Prasyarat
- Sistem operasi **Debian Linux** (VirtualBox / server lokal) dengan akses `sudo` untuk setup awal.
- Paket wajib: `apache2`, `curl`, `jq`, `git`, `cron`, `rsync`, `tree` *(otomatis diperiksa & diinstall oleh `setup_server.sh`)*.

### 1. Clone Repositori

```bash
cd ~
git clone https://github.com/<username-github>/nusantara-wib-envportal.git
cd nusantara-wib-envportal
git checkout main
```

### 2. Provisioning Server, Grup & Apache Port `8080`

Jalankan sekali menggunakan `sudo` *(aman, tidak menonaktifkan `000-default.conf` di port `80`)*:

```bash
sudo bash scripts/sysadmin/setup_server.sh "$USER"
```

> **Wajib:** Setelah selesai, **logout lalu login ulang** Debian agar keanggotaan grup `datateam` dan `adm` aktif pada sesi terminal.

Verifikasi setelah login ulang:

```bash
groups                                 # wajib menampilkan: datateam dan adm
tail -n 3 /var/log/apache2/access.log  # wajib terbaca TANPA sudo
apache2ctl configtest                  # wajib: Syntax OK
```

### 3. Setup Bare Repository & Auto-Deploy (`post-receive` + `pre-commit`)

```bash
cd ~/nusantara-wib-envportal

# Buat bare repository lokal
sudo mkdir -p /srv/git/nusantara-portal.git
sudo chown -R "$USER:datateam" /srv/git/nusantara-portal.git
sudo chmod 2775 /srv/git/nusantara-portal.git
git init --bare /srv/git/nusantara-portal.git

# Pasang Git Hooks (server-side & local)
cp hooks/post-receive /srv/git/nusantara-portal.git/hooks/post-receive
chmod 750 /srv/git/nusantara-portal.git/hooks/post-receive

cp hooks/pre-commit .git/hooks/pre-commit
chmod 750 .git/hooks/pre-commit

# Tambahkan remote 'deploy' dan lakukan auto-deploy pertama
git remote remove deploy 2>/dev/null || true
git remote add deploy /srv/git/nusantara-portal.git
git push deploy main
```

### 4. Jalankan Pipeline End-to-End & Buka Portal

```bash
# Hasilkan trafik awal ke Apache Port 8080 (termasuk 1 request 404 untuk variasi metrik)
curl -s http://localhost:8080/ > /dev/null || true
curl -s http://localhost:8080/halaman-uji-404 > /dev/null || true

# Jalankan orkestrator pipeline penuh
/opt/nusantara-portal/scripts/devops/run_pipeline.sh
```

Buka browser di Debian dan akses **`http://localhost:8080`** (tekan `Ctrl + Shift + R` jika baru memperbarui CSS).

### 5. Aktifkan Cron Otomatis & Uji Backup Terverifikasi

Pasang `crontab` **sebagai user biasa (jangan pakai `sudo crontab`)**:

```bash
crontab /opt/nusantara-portal/config/cron/crontab.example
crontab -l
```

Uji skrip backup dan verifikasi integritas SHA-256:

```bash
/opt/nusantara-portal/scripts/sysadmin/backup.sh
ls -la /var/backups/nusantara-portal/
(cd /var/backups/nusantara-portal && sha256sum -c backup_*.sha256)
```

---

## Perintah Verifikasi & Pengujian

```bash
# 1. Cek lapisan Medallion (Bronze -> Silver -> Gold)
tree /opt/nusantara-portal/data

# 2. Cek status HTTP portal & 5 dataset CSV siap unduh
curl -I http://localhost:8080/
ls -la /var/www/nusantara-portal/ /var/www/nusantara-portal/downloads/

# 3. Pantau seluruh log operasional
tail -n 10 /opt/nusantara-portal/logs/pipeline.log
tail -n 5  /opt/nusantara-portal/logs/resource.log
tail -n 5  /opt/nusantara-portal/logs/backup.log
tail -n 5  /opt/nusantara-portal/logs/deploy.log

# 4. Cek riwayat kolaborasi 3 branch Git
git log --graph --oneline --all -n 15
```

**Uji Simulasi Offline (Fault-Tolerance):** Matikan sementara Network Adapter di VirtualBox → jalankan `/opt/nusantara-portal/scripts/devops/run_pipeline.sh` → `resource.log` & `pipeline.log` akan mencatat `FAILED_NETWORK`, sementara portal di `http://localhost:8080` dan seluruh CSV lama tetap utuh tanpa error.

---

## Tim Pengembang & Alur Kolaborasi Git

Setiap anggota bekerja pada folder dan branch terpisah (*zero merge-conflict*), digabungkan melalui Pull Request (`feature/*` → `develop` → `main`), lalu di-deploy ke server lokal melalui `git push deploy main`.

| Anggota | NRP | Peran | Cakupan Modul | Folder Kerja | Branch Git |
| :--- | :---: | :--- | :--- | :--- | :--- |
| **Davin Zoe Akhmad** | `3326600003` | **Data Engineer** | Network check, Dual Ingestion (API + Apache log), Transformasi Linux Pipeline, DQ Gate, History Idempotent, Auto-Alert & VM Demo | `scripts/pipeline/` | `feature/pipeline-davin` |
| **Atika Meilinda** | `3326600009` | **SysAdmin & Web Portal** | Provisioning server, grup `datateam` + `adm`, permission, backup `.tar.gz` + `sha256sum`, Apache `:8080`, Portal HTML/CSS/SVG & `generate_web.sh` | `scripts/sysadmin/`, `config/apache/`, `web/` | `feature/sysadmin-atika` |
| **Ghazi Silkaputera Hanania** | `3326600024` | **DevOps & CI/CD** | Inisialisasi repo & branching Git, orkestrator `run_pipeline.sh` (`flock`), monitoring resource, `crontab.example`, Git Hooks `pre-commit` & `post-receive` | `scripts/devops/`, `config/cron/`, `hooks/` | `feature/devops-ghazi` |

---

*Dibuat untuk Mini Project Workshop Sistem Operasi dan Jaringan (WSOJ) — Sains Data Terapan, PENS (2026).*
