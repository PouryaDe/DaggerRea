<div align="center">

# ⚙️ DaggerRea

**هسته مستقل و بازسازی‌شده تونل برای لینوکس (`amd64` / `arm64`) — نسخه `v5.0.0`**

[![Version](https://img.shields.io/badge/Version-v5.0.0-blue.svg)](https://github.com/PouryaDe/DaggerRea/releases)
[![Arch](https://img.shields.io/badge/Linux-amd64%20%7C%20arm64-green.svg)](https://github.com/PouryaDe/DaggerRea/releases/latest)
[![License Check](https://img.shields.io/badge/License-Free-brightgreen.svg)](https://github.com/PouryaDe/DaggerRea)

[نصب سریع](#-نصب-سریع) • [ترنسپورت‌ها](#-ترنسپورتها) • [پروکسی SOCKS5](#-پروکسی-socks5) • [پورت‌فورواردینگ](#-پورتفورواردینگ) • [نمونه کانفیگ](#-نمونه-کانفیگ) • [نصب دستی](#-نصب-دستی-از-release)

</div>

---

<div dir="rtl">

## 🎯 معرفی

**DaggerRea** هسته بازسازی‌شده، پرسرعت و بدون نیاز به لایسنس برای راه‌اندازی تونل بین سرور ایران و خارج است که با باینری‌های استاتیک آماده برای معماری‌های **Linux `amd64` و `arm64`** منتشر می‌شود.

- پشتیبانی کامل از **۱۷ ترانسپورت** و **۶ پروفایل L3 TUN** با همان اسکیمای استاندارد YAML / JSON
- استفاده از سوکت لایه ۲ (`AF_PACKET` + فیلتر کرنل `BPF`) در حالت‌های Fake-TCP و IP خام
- همراه با منوی تعاملی نصب، مدیریت سرویس‌های `systemd`، تنظیم TLS، اتوتیونر، ویرایش کانفیگ و تستر لینک
- > **نکته مهم:** این نسخه بدون سیستم احراز لایسنس است؛ بنابراین برای برقراری اتصال باید **در هر دو سرور ایران (`server`) و خارج (`client`)** همین نسخه نصب شود.

---

## 🚀 نصب سریع

دستور زیر را با دسترسی `root` روی سرور ایران و سرور خارج اجرا کنید تا باینری مناسب به‌صورت خودکار دانلود شده و منوی تعاملی باز شود:

</div>

```bash
bash <(curl -fsSL https://raw.githubusercontent.com/PouryaDe/DaggerRea/main/install.sh)
```

<div dir="rtl">

### دستورات سریع خط فرمان

</div>

```bash
# Download installer script
curl -fsSL -o install.sh https://raw.githubusercontent.com/PouryaDe/DaggerRea/main/install.sh

# Install binary + systemd service only
sudo bash install.sh install

# Generate quick sample config for Iran (server) or Foreign (client)
sudo bash install.sh server
sudo bash install.sh client

# Launch interactive setup wizard directly
sudo bash install.sh server -i
sudo bash install.sh client -i

# Check service status or follow live logs
sudo bash install.sh status
sudo bash install.sh logs
```

---

<div dir="rtl">

## 📦 نصب دستی از Release

فایل‌های باینری استاتیک و فایل بررسی اصالت `SHA256SUMS` در بخش [Releases](https://github.com/PouryaDe/DaggerRea/releases) قرار دارند:

</div>

```bash
ARCH=$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')
curl -fsSL -o /usr/local/bin/daggercore "https://github.com/PouryaDe/DaggerRea/releases/latest/download/daggercore-linux-${ARCH}"
chmod +x /usr/local/bin/daggercore
daggercore -v
```

<div dir="rtl">

### دستورات کاربردی باینری

</div>

```bash
daggercore -v
daggercore -gen server > config.yaml
daggercore -gen client > config.yaml
daggercore -c /etc/DaggerConnect/config.yaml -check
daggercore -c /etc/DaggerConnect/config.yaml
```

---

<div dir="rtl">

## 🌐 ترنسپورت‌ها

تمام ۱۷ ترانسپورت و پروفایل‌های شبکه پشتیبانی می‌شوند:

| دسته | ترنسپورت‌ها | توضیحات کلیدی |
| :--- | :--- | :--- |
| **استریم کلاسیک** | `tcp` (`tcpmux`), `dc6`, `ws`, `wss`, `http`, `https` | مالتی‌پلکسینگ باینری، `0x16` TLS Peek، پشتیبانی از گواهی Self-Signed و Let's Encrypt |
| **Split-Stream & CDN** | `xhttp`, `xhttps` | حالت‌های `auto`، `stream-up`، `packet-up` روی `h2`/`h2c` و **Cloudflare CDN Reverse Mode** |
| **KCP / Gaming / Fake-TCP** | `rawmux`, `quantum`, `quantum-gaming`, `quantum+` (`qplus`), `dc-game` | هندشیک سه‌مرحله‌ای Fake-TCP روی `AF_PACKET`، قوانین خودکار `iptables RST DROP`، `P+256` TCP Lane و `P+10000` Knock |
| **پروتکل Nova** | `nova` | تبادل کلید X25519 + رمزنگاری AES-256-GCM، کنترل جریان و Pacing هوشمند |
| **لایه ۳ و کپسوله‌سازی** | `ipx`, `dcpi`, `tun` | پروفایل‌های `tcp`, `udp`, `icmp`, `gre`, `ipip`, `bip`, `proto58` روی `AF_PACKET` + قابلیت `virtual_ip` (`/30` روی `dcvip*`) |

---

## 🧦 پروکسی SOCKS5

در سمت **سرور (ایران)** می‌توان یک پروکسی SOCKS5 مستقل روی تونل فعال کرد:

</div>

```yaml
socks5:
  enabled: true
  bind: "127.0.0.1:6060"
```

<div dir="rtl">

تست اتصال از روی خود سرور ایران:

</div>

```bash
curl -x socks5h://127.0.0.1:6060 https://ifconfig.me
```

<div dir="rtl">

> برای امنیت بیشتر، آدرس `bind` را روی `127.0.0.1` نگه دارید.

---

## 🔀 پورت‌فورواردینگ

در بخش `listeners` سمت سرور می‌توانید پورت‌ها را به دو روش کوتاه (`ports`) یا کامل (`maps`) تعریف کنید:

</div>

```yaml
# Short format (forwards both TCP and UDP)
ports:
  - "2222=22"
  - "8080"

# Full format (explicit protocol and target)
maps:
  - type: tcp          # tcp | udp | both
    bind: "0.0.0.0:2083"
    target: "127.0.0.1:2083"
```

---

<div dir="rtl">

## 📝 نمونه کانفیگ

### سرور (ایران) — YAML

</div>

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

<div dir="rtl">

### کلاینت (خارج) — YAML

</div>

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

<div dir="rtl">

### نمونه JSON (مثال `nova`)

</div>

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

<div dir="rtl">

## 🔗 لینک‌ها

- **اسکریپت نصب:** [`install.sh`](https://github.com/PouryaDe/DaggerRea/blob/main/install.sh)
- **فایل‌های باینری و Hash:** [GitHub Releases](https://github.com/PouryaDe/DaggerRea/releases)

</div>
