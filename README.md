# ⚙️ DaggerRea (`DaggerConnect 5.0.0` — Reverse-Engineered Core)

<div align="center">

[![Version](https://img.shields.io/badge/version-v5.0.0-blue.svg)](https://github.com/PouryaDe/DaggerRea/releases)
[![Arch](https://img.shields.io/badge/Linux-amd64%20%7C%20arm64-green.svg)](https://github.com/PouryaDe/DaggerRea/releases/latest)
[![License Check](https://img.shields.io/badge/License--Free-100%25-brightgreen.svg)](https://github.com/PouryaDe/DaggerRea)
[![Upstream](https://img.shields.io/badge/Upstream-itsFLoKi%2FdaggerConnect-lightgrey.svg)](https://github.com/itsFLoKi/daggerConnect)

[نصب سریع](#-نصب-سریع) • [ترنسپورت‌ها](#-ترنسپورتها) • [پروکسی SOCKS5](#-پروکسی-socks5) • [پورت‌فورواردینگ](#-پورتفورواردینگ) • [نمونه کانفیگ](#-نمونه-کانفیگ) • [نصب دستی](#-نصب-دستی-از-release)

</div>

---

## 🎯 معرفی

**DaggerRea** نسخه بازسازی‌شده و بدون نیاز به لایسنس هسته **DaggerConnect v5.0.0** (ریپازیتوری اصلی: [itsFLoKi/daggerConnect](https://github.com/itsFLoKi/daggerConnect)) است که به‌صورت باینری آماده برای معماری‌های **Linux `amd64` و `arm64`** منتشر می‌شود.

- پشتیبانی کامل از هر **۱۷ ترانسپورت** و هر **۶ پروفایل L3 TUN** با همان اسکیمای کانفیگ YAML / JSON رسمی
- استفاده از سوکت لایه ۲ (**`AF_PACKET` + فیلتر کرنل `BPF`**) در ترانسپورت‌های Fake-TCP و IP خام
- شامل اسکریپت نصب و منوی تعاملی مدیریت سرویس‌ها (`systemd`)، تنظیم TLS، اتوتیونر، تغییر کانفیگ و تستر لینک
- > **نکته مهم:** این نسخه فاقد سیستم احراز لایسنس آنلاین نسخه بسته رسمی است؛ بنابراین برای برقراری تونل باید **در هر دو سرور ایران (`server`) و خارج (`client`)** همین نسخه نصب شود.

---

## 🚀 نصب سریع

دستور زیر را در هر دو سرور ایران و خارج (با دسترسی `root`) اجرا کنید تا باینری مناسب معماری سرور از آخرین Release دانلود شده و منوی تعاملی نصب باز شود:

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/PouryaDe/DaggerRea/main/install.sh)
```

### دستورات غیریکپارچه (CLI سریع)

```bash
# دانلود اسکریپت
curl -fsSL -o install.sh https://raw.githubusercontent.com/PouryaDe/DaggerRea/main/install.sh

# نصب فقط باینری + سرویس systemd
sudo bash install.sh install

# ساخت سریع کانفیگ نمونه ایران یا خارج
sudo bash install.sh server
sudo bash install.sh client

# ویزارد تعاملی مستقیم برای ایران یا خارج
sudo bash install.sh server -i
sudo bash install.sh client -i

# مشاهده وضعیت و لاگ سرویس
sudo bash install.sh status
sudo bash install.sh logs
```

---

## 📦 نصب دستی از Release

فایل‌های باینری استاتیک به‌همراه فایل بررسی اصالت `SHA256SUMS` در بخش [Releases](https://github.com/PouryaDe/DaggerRea/releases) قرار دارند:

```bash
# تشخیص معماری و دانلود باینری مناسب (amd64 یا arm64)
ARCH=$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')
curl -fsSL -o /usr/local/bin/daggercore "https://github.com/PouryaDe/DaggerRea/releases/latest/download/daggercore-linux-${ARCH}"
chmod +x /usr/local/bin/daggercore
daggercore -v
```

### دستورات مفید باینری

```bash
daggercore -v                                  # نمایش نسخه
daggercore -gen server > config.yaml           # تولید کانفیگ نمونه سرور (ایران)
daggercore -gen client > config.yaml           # تولید کانفیگ نمونه کلاینت (خارج)
daggercore -c /etc/DaggerConnect/config.yaml -check   # بررسی صحت کانفیگ پیش از اجرا
daggercore -c /etc/DaggerConnect/config.yaml          # اجرای مستقیم هسته
```

---

## 🌐 ترنسپورت‌ها

تمام ۱۷ ترانسپورت اصلی پشتیبانی می‌شوند:

| دسته | ترانسپورت‌ها | توضیحات کلیدی |
| :--- | :--- | :--- |
| **استریم کلاسیک** | `tcp` (`tcpmux`), `dc6`, `ws`, `wss`, `http`, `https` | مالتی‌پلکسینگ باینری، `0x16` TLS Peek، پشتیبانی کامل از گواهی Self-Signed / Let's Encrypt |
| **Split-Stream & CDN** | `xhttp`, `xhttps` | حالت‌های `auto`، `stream-up`، `packet-up` روی `h2`/`h2c` و پشتیبانی از **Cloudflare CDN Reverse Mode** |
| **KCP / Gaming / Fake-TCP** | `rawmux`, `quantum`, `quantum-gaming`, `quantum+` (`qplus`), `dc-game` | هندشیک سه‌مرحله‌ای Fake-TCP روی `AF_PACKET`، قوانین خودکار `iptables RST DROP`، `P+256` TCP Lane و `P+10000` Knock |
| **اختصاصی Nova** | `nova` | رمزنگاری X25519 + AES-256-GCM، کنترل جریان و Pacing هوشمند روی Fake-TCP / TCP Lane |
| **لایه ۳ و کپسوله‌سازی** | `ipx`, `dcpi`, `tun` | پروفایل‌های `tcp`, `udp`, `icmp`, `gre`, `ipip`, `bip`, `proto58` روی `AF_PACKET` + قابلیت `virtual_ip` (`/30` روی `dcvip*`) |

---

## 🧦 پروکسی SOCKS5

سمت **سرور (ایران)** می‌توان یک پروکسی SOCKS5 مستقل روی تونل فعال کرد:

```yaml
socks5:
  enabled: true
  bind: "127.0.0.1:6060"
```

تست اتصال روی خود سرور ایران:

```bash
curl -x socks5h://127.0.0.1:6060 https://ifconfig.me
```

> برای امنیت بیشتر، آدرس بایند را روی `127.0.0.1` نگه دارید.

---

## 🔀 پورت‌فورواردینگ

در بخش `listeners` سمت سرور می‌توانید پورت‌ها را به دو شکل ساده (`ports`) یا دقیق (`maps`) تعریف کنید:

```yaml
# فرمت کوتاه (TCP و UDP هم‌زمان)
ports:
  - "2222=22"
  - "8080"

# فرمت دقیق
maps:
  - type: tcp          # tcp | udp | both
    bind: "0.0.0.0:2083"
    target: "127.0.0.1:2083"
```

---

## 📝 نمونه کانفیگ

### سرور (ایران) — YAML

```yaml
mode: server
transport: quantum+
psk: "YOUR_STRONG_SECRET_KEY"
log_level: info

listeners:
  - addr: "0.0.0.0:443"
    transport: quantum+
    maps:
      - type: both
        bind: "0.0.0.0:2083"
        target: "127.0.0.1:2083"

socks5:
  enabled: true
  bind: "127.0.0.1:6060"

advanced:
  auto_tune: true
  keepalive_sec: 5
  dead_timeout_sec: 25
```

### کلاینت (خارج) — YAML

```yaml
mode: client
transport: quantum+
psk: "YOUR_STRONG_SECRET_KEY"
log_level: info

paths:
  - transport: quantum+
    addr: "IRAN_SERVER_IP:443"
    connection_pool: 2
    aggressive_pool: true
    retry_interval: 2
    dial_timeout: 10

advanced:
  auto_tune: true
  keepalive_sec: 5
  dead_timeout_sec: 25
```

### نمونه JSON سرور و کلاینت (مثال `nova` یا `tcp`)

```json
{
  "mode": "server",
  "transport": "nova",
  "psk": "YOUR_STRONG_SECRET_KEY",
  "log_level": "info",
  "listeners": [
    {
      "addr": "0.0.0.0:8443",
      "transport": "nova",
      "maps": [
        { "type": "both", "bind": "0.0.0.0:2083", "target": "127.0.0.1:2083" }
      ]
    }
  ],
  "socks5": { "enabled": false, "bind": "" }
}
```

---

## 🔗 منابع

- **اسکریپت نصب:** [`install.sh`](https://github.com/PouryaDe/DaggerRea/blob/main/install.sh)
- **فایل‌های باینری و Hash:** [GitHub Releases](https://github.com/PouryaDe/DaggerRea/releases)
- **پروژه اصلی مرجع:** [itsFLoKi/daggerConnect](https://github.com/itsFLoKi/daggerConnect)
