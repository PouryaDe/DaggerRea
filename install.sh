#!/usr/bin/env bash
set -euo pipefail

# DaggerConnect 5.0 (Clean Go Rewrite) — Full 1-to-1 Interactive Setup & Service Manager
# Supports all 17 transports, Virtual IP (/30 dcvipN), TUN (6 profiles + dcpi_mode + IP spoof),
# xhttps Cloudflare CDN Reverse Mode, Let's Encrypt / Self-signed (DNS+IP SAN) / Custom TLS,
# multi-service management, Service Control, Edit Config (with -check & auto-revert),
# Recent/Live Logs, Selective/All Remove, and Link Tester (port 20000).
# 100% license-free for Linux amd64 and arm64.

BIN_TARGET="/usr/local/bin/daggercore"
CONFIG_DIR="/etc/DaggerConnect"
TLS_DIR="/etc/daggerconnect/tls"
SERVICE_NAME="daggerconnect"
CONFIG_FILE="${CONFIG_DIR}/config.yaml"
SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"

GITHUB_REPO="PouryaDe/DaggerRea"
RELEASE_BASE="https://github.com/${GITHUB_REPO}/releases/latest/download"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd -P || true)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR:-/}/.." 2>/dev/null && pwd -P || true)"

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
DIM='\033[2m'
NC='\033[0m'
if [ ! -t 1 ] || [ "${TERM:-dumb}" = dumb ] || [ -n "${NO_COLOR+x}" ]; then
  RED='' GREEN='' YELLOW='' CYAN='' BOLD='' DIM='' NC=''
fi

info() { printf '  %b[i]%b %s\n' "$CYAN" "$NC" "$*"; }
ok()   { printf '  %b[+]%b %s\n' "$GREEN" "$NC" "$*"; }
warn() { printf '  %b[!]%b %s\n' "$YELLOW" "$NC" "$*"; }
err()  { printf '  %b[x]%b %s\n' "$RED" "$NC" "$*" >&2; }
hr()   { printf '\n%b  %s%b\n\n' "$BOLD" "$*" "$NC"; }

usage() {
  cat <<'EOF'
Usage: install.sh [command] [options]

Commands:
  (no args) | menu | wizard   Launch 1-to-1 interactive setup & management menu
  install [--bin PATH]        Install binary + systemd unit (auto-detects bin/daggercore-linux-<arch>)
  server [--interactive|-i]   Configure Iran (server): default -gen quick config, -i for wizard
  client [--interactive|-i]   Configure Foreign (client): default -gen quick config, -i for wizard
  status                      Show systemd status for managed services
  logs                        Follow systemd journal logs
  uninstall                   Stop default service and remove unit & binary (keeps /etc/DaggerConnect)
  -h, --help                  Show this help
EOF
}

require_root() {
  if [ "$(id -u)" -ne 0 ]; then
    err "Run as root (sudo bash install.sh)."
    exit 1
  fi
}

detect_arch() {
  case "$(uname -m)" in
    x86_64|amd64) echo "amd64" ;;
    aarch64|arm64) echo "arm64" ;;
    *)
      err "Unsupported architecture: $(uname -m)"
      exit 1
      ;;
  esac
}

detect_public_ip() {
  ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") {print $(i+1); exit}}' || true
}

ensure_deps() {
  local need=()
  command -v curl >/dev/null 2>&1 || need+=(curl)
  command -v python3 >/dev/null 2>&1 || need+=(python3)
  command -v iptables >/dev/null 2>&1 || need+=(iptables)
  command -v ip >/dev/null 2>&1 || need+=(iproute2)
  command -v openssl >/dev/null 2>&1 || need+=(openssl)
  [ "${#need[@]}" -eq 0 ] && return 0

  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -qq >/dev/null 2>&1 || true
    DEBIAN_FRONTEND=noninteractive apt-get install -y -qq "${need[@]}" >/dev/null 2>&1 || true
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q "${need[@]}" >/dev/null 2>&1 || true
  elif command -v yum >/dev/null 2>&1; then
    yum install -y -q "${need[@]}" >/dev/null 2>&1 || true
  fi
}

ask() {
  local __var="$1" __prompt="$2" __default="${3:-}" __ans=""
  while true; do
    if [ -n "$__default" ]; then
      printf '  %b?%b %s [%s]: ' "$CYAN" "$NC" "$__prompt" "$__default"
    else
      printf '  %b?%b %s: ' "$CYAN" "$NC" "$__prompt"
    fi
    if ! read -r __ans; then
      printf '\n' >&2
      return 130
    fi
    [ -z "$__ans" ] && [ -n "$__default" ] && __ans="$__default"
    case "$__prompt" in
      *'(y/n)'*)
        case "${__ans,,}" in
          y|yes) __ans="y" ;;
          n|no)  __ans="n" ;;
          *) warn "Enter y or n."; continue ;;
        esac ;;
      *'(yes/no)'*)
        case "${__ans,,}" in
          yes) __ans="yes" ;;
          no)  __ans="no" ;;
          *) warn "Enter yes or no."; continue ;;
        esac ;;
    esac
    break
  done
  printf -v "$__var" '%s' "$__ans"
}

ask_required() {
  local __var="$1" __prompt="$2" __ans=""
  while true; do
    ask __ans "$__prompt" "" || return $?
    if [ -n "$__ans" ]; then
      printf -v "$__var" '%s' "$__ans"
      return 0
    fi
    warn "Value is required."
  done
}

ask_num_range() {
  local __var="$1" __prompt="$2" __default="$3" __min="$4" __max="$5" __ans=""
  while true; do
    ask __ans "$__prompt" "$__default" || return $?
    if [[ "$__ans" =~ ^[0-9]{1,9}$ ]] && (( 10#$__ans >= __min && 10#$__ans <= __max )); then
      printf -v "$__var" '%s' "$((10#$__ans))"
      return 0
    fi
    warn "Enter a number between ${__min} and ${__max}."
  done
}

validate_ip() {
  local value="$1" part
  [[ "$value" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  local -a octets
  IFS=. read -r -a octets <<< "$value"
  for part in "${octets[@]}"; do
    [[ "$part" == "0" || "$part" != 0* ]] || return 1
    (( 10#$part <= 255 )) || return 1
  done
}

validate_ipv6() {
  python3 -c '
import ipaddress, sys
try:
    v = sys.argv[1].strip("[]")
    if "%" in v: raise ValueError()
    ip = ipaddress.ip_address(v)
    sys.exit(0 if ip.version == 6 and not ip.is_multicast and not ip.is_loopback and not ip.is_link_local and ip.ipv4_mapped is None else 1)
except ValueError:
    sys.exit(1)
' "$1"
}

service_name_taken_by_system() {
  local name="$1"
  local f="/etc/systemd/system/${name}.service"
  if [ -f "/lib/systemd/system/${name}.service" ] || [ -f "/usr/lib/systemd/system/${name}.service" ]; then
    return 0
  fi
  [ -f "$f" ] && ! grep -qE 'daggercore|DaggerConnect' "$f"
}

set_service_paths() {
  local svc="$1" fmt="${2:-json}"
  SERVICE_NAME="$svc"
  SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
  if [ -f "${CONFIG_DIR}/${SERVICE_NAME}.json" ]; then
    CONFIG_FILE="${CONFIG_DIR}/${SERVICE_NAME}.json"
  elif [ -f "${CONFIG_DIR}/${SERVICE_NAME}.yaml" ]; then
    CONFIG_FILE="${CONFIG_DIR}/${SERVICE_NAME}.yaml"
  elif [ "$SERVICE_NAME" = "daggerconnect" ] && [ -f "${CONFIG_DIR}/config.yaml" ]; then
    CONFIG_FILE="${CONFIG_DIR}/config.yaml"
  else
    CONFIG_FILE="${CONFIG_DIR}/${SERVICE_NAME}.${fmt}"
  fi
}

list_services() {
  local found=() cfg name unit
  [ -d "$CONFIG_DIR" ] || return 0
  for cfg in "${CONFIG_DIR}"/*.json "${CONFIG_DIR}"/*.yaml; do
    [ -f "$cfg" ] || continue
    name="$(basename "$cfg")"
    name="${name%.*}"
    if [ "$name" = "config" ] && [ -f "/etc/systemd/system/daggerconnect.service" ]; then
      found+=("daggerconnect.service")
      continue
    fi
    unit="/etc/systemd/system/${name}.service"
    if [ -f "$unit" ] && grep -qE 'daggercore|DaggerConnect' "$unit" 2>/dev/null; then
      found+=("${name}.service")
    fi
  done
  [ "${#found[@]}" -eq 0 ] && return 0
  printf '%s\n' "${found[@]}" | sort -u
}

PICKED_SVC=""
pick_service() {
  PICKED_SVC=""
  local prompt="${1:-Select service}"
  mapfile -t SERVICES < <(list_services)
  if [ "${#SERVICES[@]}" -eq 0 ]; then
    warn "No DaggerConnect services found."
    return 1
  fi
  if [ "${#SERVICES[@]}" -eq 1 ]; then
    PICKED_SVC="${SERVICES[0]}"
    return 0
  fi
  echo -e "  ${BOLD}Available services:${NC}"
  local i st idx=1
  for i in "${!SERVICES[@]}"; do
    if systemctl is-active --quiet "${SERVICES[$i]}" 2>/dev/null; then
      st="${GREEN}running${NC}"
    else
      st="${RED}stopped${NC}"
    fi
    printf '    %d)  %s   [%b]\n' "$((i + 1))" "${SERVICES[$i]}" "$st"
  done
  echo ""
  ask_num_range idx "$prompt" 1 1 "${#SERVICES[@]}"
  PICKED_SVC="${SERVICES[$((idx - 1))]}"
  return 0
}

find_service_config() {
  local svc="${1%.service}" cfg=""
  cfg=$(sed -n 's/^ExecStart=.* -c //p' "/etc/systemd/system/${svc}.service" 2>/dev/null | head -1 || true)
  if [ -n "$cfg" ] && [ -f "$cfg" ]; then
    printf '%s\n' "$cfg"
    return 0
  fi
  for cand in "${CONFIG_DIR}/${svc}.json" "${CONFIG_DIR}/${svc}.yaml" "${CONFIG_DIR}/config.yaml"; do
    if [ -f "$cand" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
  done
  return 1
}

install_binary() {
  local src_bin="${1:-}" arch tmp_dir=""
  arch="$(detect_arch)"

  if [ -z "$src_bin" ]; then
    if [ -n "${REPO_ROOT}" ] && [ -x "${REPO_ROOT}/bin/daggercore-linux-${arch}" ]; then
      src_bin="${REPO_ROOT}/bin/daggercore-linux-${arch}"
    elif [ -n "${SCRIPT_DIR}" ] && [ -x "${SCRIPT_DIR}/daggercore-linux-${arch}" ]; then
      src_bin="${SCRIPT_DIR}/daggercore-linux-${arch}"
    else
      local asset_name="daggercore-linux-${arch}"
      local bin_url="${RELEASE_BASE}/${asset_name}"
      local sum_url="${RELEASE_BASE}/SHA256SUMS"
      tmp_dir="$(mktemp -d)"
      src_bin="${tmp_dir}/${asset_name}"

      info "Downloading ${asset_name} from ${GITHUB_REPO} releases..."
      if command -v curl >/dev/null 2>&1; then
        if ! curl -fsSL --retry 3 --connect-timeout 15 -o "$src_bin" "$bin_url"; then
          rm -rf "$tmp_dir"
          err "Failed to download ${bin_url}"
          return 1
        fi
        curl -fsSL --connect-timeout 10 -o "${tmp_dir}/SHA256SUMS" "$sum_url" >/dev/null 2>&1 || true
      elif command -v wget >/dev/null 2>&1; then
        if ! wget -qO "$src_bin" "$bin_url"; then
          rm -rf "$tmp_dir"
          err "Failed to download ${bin_url}"
          return 1
        fi
        wget -qO "${tmp_dir}/SHA256SUMS" "$sum_url" >/dev/null 2>&1 || true
      else
        rm -rf "$tmp_dir"
        err "Neither curl nor wget is available. Install curl or pass --bin <path>."
        return 1
      fi

      if [ -s "${tmp_dir}/SHA256SUMS" ] && command -v sha256sum >/dev/null 2>&1; then
        if grep -E "  ${asset_name}$" "${tmp_dir}/SHA256SUMS" > "${tmp_dir}/want.sha256" 2>/dev/null; then
          if ! (cd "$tmp_dir" && sha256sum -c want.sha256 >/dev/null 2>&1); then
            rm -rf "$tmp_dir"
            err "SHA-256 checksum verification failed for ${asset_name}!"
            return 1
          fi
          ok "SHA-256 checksum verified."
        fi
      fi
    fi
  fi

  install -d -m 0755 /usr/local/bin "${CONFIG_DIR}"
  install -m 0755 "$src_bin" "${BIN_TARGET}"
  [ -n "$tmp_dir" ] && rm -rf "$tmp_dir"
  ok "Installed binary -> ${BIN_TARGET} ($("${BIN_TARGET}" -v))"
}

ensure_binary_present() {
  if [ ! -x "${BIN_TARGET}" ]; then
    ensure_deps
    install_binary ""
  fi
}

write_systemd_unit() {
  cat > "${SERVICE_FILE}" <<UNIT
[Unit]
Description=DaggerConnect 5.0 Tunnel Core (${SERVICE_NAME})
After=network-online.target
Wants=network-online.target
StartLimitIntervalSec=0

[Service]
Type=simple
User=root
ExecStart=${BIN_TARGET} -c ${CONFIG_FILE}
Restart=always
RestartSec=3
TimeoutStopSec=20
KillSignal=SIGTERM
LimitNOFILE=1048576
AmbientCapabilities=CAP_NET_ADMIN CAP_NET_RAW CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_ADMIN CAP_NET_RAW CAP_NET_BIND_SERVICE
StandardOutput=journal
StandardError=journal
SyslogIdentifier=DaggerConnect

[Install]
WantedBy=multi-user.target
UNIT

  if command -v systemctl >/dev/null 2>&1; then
    systemctl daemon-reload
    systemctl enable "${SERVICE_NAME}" >/dev/null 2>&1 || true
    ok "Installed & enabled systemd unit -> ${SERVICE_FILE}"
  fi
}

start_service() {
  local waited=0
  SERVICE_STARTED="false"
  if ! command -v systemctl >/dev/null 2>&1; then
    warn "systemctl not found; start manually: ${BIN_TARGET} -c ${CONFIG_FILE}"
    return 0
  fi
  systemctl restart "${SERVICE_NAME}"
  while [ "$waited" -lt 6 ]; do
    sleep 1
    waited=$((waited + 1))
    systemctl is-active --quiet "${SERVICE_NAME}" || break
  done
  if systemctl is-active --quiet "${SERVICE_NAME}"; then
    SERVICE_STARTED="true"
    ok "Service ${SERVICE_NAME} is running."
  else
    warn "Service failed to stay active. Recent logs:"
    journalctl -u "${SERVICE_NAME}" -n 20 --no-pager || true
  fi
}

generate_quick_config() {
  local role="$1"
  ensure_binary_present
  install -d -m 0700 "${CONFIG_DIR}"
  set_service_paths "daggerconnect" "yaml"
  [ -f "${CONFIG_FILE}" ] && cp "${CONFIG_FILE}" "${CONFIG_FILE}.bak.$(date +%s)"
  "${BIN_TARGET}" -gen "${role}" > "${CONFIG_FILE}"
  chmod 0600 "${CONFIG_FILE}"
  "${BIN_TARGET}" -c "${CONFIG_FILE}" -check
  write_systemd_unit
  ok "Generated and validated ${role} config -> ${CONFIG_FILE}"
}

ask_service_name() {
  local label="" overwrite=""
  while true; do
    ask label "Service name" "daggerconnect"
    if [ -z "$label" ] || ! [[ "$label" =~ ^[A-Za-z0-9_-]+$ ]]; then
      warn "Only letters, numbers, - and _ are allowed."
      continue
    fi
    if service_name_taken_by_system "$label"; then
      warn "A system service named ${label} already exists. Choose another name."
      continue
    fi
    if [ -f "/etc/systemd/system/${label}.service" ] || [ -f "${CONFIG_DIR}/${label}.json" ] || [ -f "${CONFIG_DIR}/${label}.yaml" ]; then
      warn "Service or config already exists: ${label}"
      ask overwrite "Overwrite? (y/n)" "n"
      [ "$overwrite" = "y" ] || continue
    fi
    break
  done
  SERVICE_NAME="$label"
  SERVICE_FILE="/etc/systemd/system/${SERVICE_NAME}.service"
  CONFIG_FILE="${CONFIG_DIR}/${SERVICE_NAME}.json"
  info "Service Name : ${SERVICE_NAME}"
  info "Config File  : ${CONFIG_FILE}"
}

ask_pair_profile_id() {
  info "Match the profile ID on both ends (default is fine for single tunnel)."
  while true; do
    ask PAIR_PROFILE_ID "Pairing profile ID" "default"
    if [[ "$PAIR_PROFILE_ID" =~ ^[A-Za-z0-9][A-Za-z0-9_.-]{0,63}$ ]]; then
      break
    fi
    warn "Use 1-64 ASCII letters, digits, dots, underscores or hyphens."
  done
}

ask_psk() {
  local side="$1" gen_psk=""
  if [ "$side" = "server" ]; then
    if command -v openssl >/dev/null 2>&1; then
      gen_psk="$(openssl rand -hex 16)"
    else
      gen_psk="$(tr -dc 'a-f0-9' </dev/urandom | head -c 32 || echo 'daggerconnect-secret-key-500')"
    fi
    ask PSK "Pre-Shared Key (PSK; match on client)" "$gen_psk"
  else
    ask_required PSK "Pre-Shared Key (PSK; must match server)"
  fi
}

ask_transport() {
  echo ""
  echo -e "  ${BOLD}Transport (1-17):${NC}"
  local transports=(
    "tcp" "ws" "wss" "http" "https"
    "quantum" "quantum+" "tun" "xhttp" "xhttps"
    "dc6" "quantum-gaming" "nova" "rawmux" "dc-game" "ipx" "dcpi"
  )
  local i=1 t ch=""
  QM_PROFILE=""
  for t in "${transports[@]}"; do
    if [ "$i" -eq 14 ]; then
      echo -e "  ${DIM}--- Core-only advanced transports ---${NC}"
    fi
    printf '   %2d) %s\n' "$i" "$t"
    i=$((i + 1))
  done
  echo ""
  while true; do
    ask ch "Transport" "1"
    case "$ch" in
      1|tcp) TRANSPORT="tcp"; break ;;
      2|ws) TRANSPORT="ws"; break ;;
      3|wss) TRANSPORT="wss"; break ;;
      4|http) TRANSPORT="http"; break ;;
      5|https) TRANSPORT="https"; break ;;
      6|quantum) TRANSPORT="quantum"; break ;;
      7|quantum+|quantumplus|qplus) TRANSPORT="quantum+"; break ;;
      8|tun) TRANSPORT="tun"; break ;;
      9|xhttp) TRANSPORT="xhttp"; break ;;
      10|xhttps) TRANSPORT="xhttps"; break ;;
      11|dc6|dc-6) TRANSPORT="dc6"; break ;;
      12|quantum-gaming|quantumgaming|qgaming)
        TRANSPORT="quantum"; QM_PROFILE="gaming"
        info "quantum-gaming sets quantum.profile=gaming. Select on BOTH ends."
        break ;;
      13|nova) TRANSPORT="nova"; break ;;
      14|rawmux|raw) TRANSPORT="rawmux"; break ;;
      15|dc-game|dcgame) TRANSPORT="dc-game"; break ;;
      16|ipx) TRANSPORT="ipx"; break ;;
      17|dcpi) TRANSPORT="dcpi"; break ;;
      *) warn "Please enter 1-17 or a valid transport name." ;;
    esac
  done
}

install_certbot() {
  command -v certbot >/dev/null 2>&1 && return 0
  info "Installing certbot..."
  if command -v apt-get >/dev/null 2>&1; then
    apt-get update -qq && apt-get install -y -qq certbot
  elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q certbot
  elif command -v yum >/dev/null 2>&1; then
    yum install -y -q certbot
  else
    err "Cannot install certbot automatically; install manually."
    return 1
  fi
}

obtain_cert_auto() {
  local domain="$1"
  local cert_dir="/etc/letsencrypt/live/${domain}"
  install_certbot || return 1
  if ss -tlnp 2>/dev/null | grep -q ':80 '; then
    err "Port 80 is busy. Free port 80 before requesting a Let's Encrypt certificate."
    return 1
  fi
  certbot certonly --standalone --non-interactive --agree-tos --register-unsafely-without-email -d "$domain" --http-01-port 80
  CERT_FILE="${cert_dir}/fullchain.pem"
  KEY_FILE="${cert_dir}/privkey.pem"
  [ -f "$CERT_FILE" ] && [ -f "$KEY_FILE" ] || { err "Certificate not found in ${cert_dir}"; return 1; }
  local hook_dir="/etc/letsencrypt/renewal-hooks/deploy"
  mkdir -p "$hook_dir"
  cat > "${hook_dir}/daggerconnect-${SERVICE_NAME}.sh" <<EOF
#!/bin/bash
systemctl restart ${SERVICE_NAME} 2>/dev/null || true
EOF
  chmod +x "${hook_dir}/daggerconnect-${SERVICE_NAME}.sh"
  ok "Let's Encrypt certificate & auto-renew hook installed."
}

make_self_signed_cert() {
  local domain="${1:-daggerconnect.local}" san="DNS:${1:-daggerconnect.local}" pub_ip=""
  pub_ip="$(detect_public_ip)"
  [ -n "$pub_ip" ] && san="${san},IP:${pub_ip}"
  install -d -m 0755 "$TLS_DIR"
  CERT_FILE="${TLS_DIR}/${SERVICE_NAME}.crt"
  KEY_FILE="${TLS_DIR}/${SERVICE_NAME}.key"
  if ! openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
      -keyout "$KEY_FILE" -out "$CERT_FILE" \
      -subj "/CN=${domain}" -addext "subjectAltName=${san}" >/dev/null 2>&1; then
    openssl req -x509 -newkey rsa:2048 -sha256 -days 3650 -nodes \
      -keyout "$KEY_FILE" -out "$CERT_FILE" -subj "/CN=${domain}" >/dev/null 2>&1
  fi
  chmod 0600 "$KEY_FILE"
  chmod 0644 "$CERT_FILE"
  ok "Self-signed cert created: ${CERT_FILE} (SAN=${san})"
}

ask_ssl_cert() {
  echo ""
  echo -e "  ${BOLD}Certificate:${NC}"
  echo "    1)  Self-signed (includes DNS + IP SAN)"
  echo "    2)  Let's Encrypt (requires DNS + TCP 80)"
  echo "    3)  Custom"
  echo ""
  local ssl_ch="" def_domain="${XHTTP_CDN_HOST:-${HTTP_DOMAIN:-daggerconnect.local}}"
  while true; do
    ask ssl_ch "Certificate" "1"
    case "$ssl_ch" in
      1|self|selfsigned) SSL_MODE="self"; break ;;
      2|auto|letsencrypt) SSL_MODE="auto"; break ;;
      3|custom) SSL_MODE="custom"; break ;;
      *) warn "Choose 1, 2 or 3." ;;
    esac
  done
  case "$SSL_MODE" in
    self)
      ask DOMAIN "Domain name" "$def_domain"
      make_self_signed_cert "$DOMAIN"
      ;;
    auto)
      ask_required DOMAIN "Domain name (e.g. tunnel.example.com)"
      obtain_cert_auto "$DOMAIN"
      ;;
    custom)
      while true; do
        ask_required CERT_FILE "Certificate file path"
        [ -f "$CERT_FILE" ] && break
        warn "File not found: ${CERT_FILE}"
      done
      while true; do
        ask_required KEY_FILE "Private key file path"
        [ -f "$KEY_FILE" ] && break
        warn "File not found: ${KEY_FILE}"
      done
      ;;
  esac
}

ask_xhttp() {
  local side="$1"
  echo ""
  echo -e "  ${BOLD}xhttp settings${NC}"
  ask XHTTP_PATH "URL path (must match the other side)" "/api/v2"
  [[ "$XHTTP_PATH" == /* ]] || XHTTP_PATH="/${XHTTP_PATH}"
  if [ "$side" = "client" ]; then
    echo "    1) auto"
    echo "    2) streaming (stream-up)"
    echo "    3) sequenced (packet-up)"
    local mc=""
    while true; do
      ask mc "Upload mode" "1"
      case "$mc" in
        1|auto) XHTTP_MODE="auto"; break ;;
        2|stream|streaming|stream-up) XHTTP_MODE="stream-up"; break ;;
        3|packet|sequenced|packet-up) XHTTP_MODE="packet-up"; break ;;
        *) warn "Choose 1-3." ;;
      esac
    done
  else
    XHTTP_MODE="auto"
  fi
}

ask_xhttp_cdn() {
  local side="$1" choice="n"
  XHTTP_CDN="false"; XHTTP_CDN_HOST=""; XHTTP_CDN_PORT="443"; XHTTP_CDN_IPS=""
  XHTTP_INSECURE="true"; XHTTP_ORIGIN_PORT="8443"; XHTTP_PEER_IP=""; XHTTP_PUBLIC_IP=""; XHTTP_CDN_POOL="6"
  echo ""
  ask choice "Use Cloudflare CDN? (y/n)" "n"
  [ "$choice" = "y" ] || return 0
  XHTTP_CDN="true"

  if [ "$side" = "client" ]; then
    info "Cloudflare connects to THIS machine (Origin). Open Origin port in firewall."
    ask_num_range XHTTP_ORIGIN_PORT "Origin port" 8443 1 65535
    local mine=""
    mine="$(detect_public_ip)"
    while true; do
      ask XHTTP_PUBLIC_IP "Client public IPv4 (blank = skip)" "$mine"
      [ -z "$XHTTP_PUBLIC_IP" ] && break
      validate_ip "$XHTTP_PUBLIC_IP" && break
      warn "Invalid IPv4 address."
    done
    local ins="n"
    ask ins "Allow insecure TLS on CDN origin dial? (y/n)" "n"
    [ "$ins" = "y" ] && XHTTP_INSECURE="true" || XHTTP_INSECURE="false"
    return 0
  fi

  ask_required XHTTP_CDN_HOST "Cloudflare-proxied domain (e.g. cdn.example.com)"
  info "Cloudflare HTTPS ports: 443, 2053, 2083, 2087, 2096, 8443"
  ask_num_range XHTTP_CDN_PORT "CDN Port" 443 1 65535
  while true; do
    ask_required XHTTP_CDN_IPS "Edge IPv4 addresses (comma-separated)"
    local valid=1 ip
    IFS=',' read -ra _ips <<< "$XHTTP_CDN_IPS"
    for ip in "${_ips[@]}"; do
      ip="$(echo "$ip" | xargs)"
      [ -z "$ip" ] && continue
      validate_ip "$ip" || { warn "Invalid IP: $ip"; valid=0; break; }
    done
    [ "$valid" -eq 1 ] && break
  done
  ask_num_range XHTTP_CDN_POOL "Connections" 6 1 64
  while true; do
    ask XHTTP_PEER_IP "Client IPv4 (blank = any)" ""
    [ -z "$XHTTP_PEER_IP" ] && break
    validate_ip "$XHTTP_PEER_IP" && break
    warn "Invalid IPv4 address."
  done
  local ins="y"
  ask ins "Allow insecure TLS to Cloudflare edge? (y/n)" "y"
  [ "$ins" = "y" ] && XHTTP_INSECURE="true" || XHTTP_INSECURE="false"
}

ask_quantum_settings() {
  local side="$1"
  ask_num_range QM_MTU "MTU" 1350 512 9000
  while true; do
    ask QM_BLOCK "Header cipher (salsa20/aes/none; match both ends)" "salsa20"
    case "$QM_BLOCK" in
      aes|salsa20|none) break ;;
      *) warn "Choose aes, salsa20 or none." ;;
    esac
  done
  ask QM_IFACE "Network interface (optional, blank = auto-detect)" ""
  SPOOF_SRC_IP=""; SPOOF_DST_IP=""; LISTENER_SPOOF_IP=""; LISTENER_REAL_IP=""; PATH_SERVER_SPOOF=""
  local sp="n"
  ask sp "Enable Fake-TCP IP Spoof (y/n)" "n"
  if [ "$sp" = "y" ]; then
    ask SPOOF_SRC_IP "Spoof Source IP (optional)" ""
    ask SPOOF_DST_IP "Spoof Dest IP (optional)" ""
    if [ "$side" = "server" ]; then
      ask LISTENER_SPOOF_IP "Client Spoof IP (optional)" ""
      ask LISTENER_REAL_IP "Client Real IP (optional)" ""
    else
      ask PATH_SERVER_SPOOF "Server Spoof IP (optional)" ""
    fi
  fi
}

ask_tun_settings() {
  local side="$1" pc="" def_ip=""
  echo ""
  echo -e "  ${BOLD}TUN encapsulation:${NC}"
  echo "    1) tcp   2) udp   3) icmp   4) gre   5) ipip   6) bip"
  while true; do
    ask pc "Profile (match both ends)" "1"
    case "$pc" in
      1|tcp) TUN_PROFILE="tcp"; break ;;
      2|udp) TUN_PROFILE="udp"; break ;;
      3|icmp) TUN_PROFILE="icmp"; break ;;
      4|gre) TUN_PROFILE="gre"; break ;;
      5|ipip) TUN_PROFILE="ipip"; break ;;
      6|bip) TUN_PROFILE="bip"; break ;;
      *) warn "Choose 1-6." ;;
    esac
  done
  TUN_L4_PORT="8443"
  if [ "$TUN_PROFILE" = "tcp" ] || [ "$TUN_PROFILE" = "udp" ]; then
    ask_num_range TUN_L4_PORT "Service port (match both ends)" 443 1 65535
  fi
  def_ip="$(detect_public_ip)"
  if [ "$side" = "server" ]; then
    ask TUN_LOCAL_IP "Server real IP" "$def_ip"
    ask_required TUN_PEER_IP "Client real IP"
    ask TUN_LOCAL_ADDR  "TUN local IP (server side)" "10.0.0.1"
    ask TUN_REMOTE_ADDR "TUN remote IP (client side)" "10.0.0.2"
  else
    ask TUN_LOCAL_IP "Client real IP" "$def_ip"
    ask_required TUN_PEER_IP "Server real IP"
    ask TUN_LOCAL_ADDR  "TUN local IP (client side)" "10.0.0.2"
    ask TUN_REMOTE_ADDR "TUN remote IP (server side)" "10.0.0.1"
  fi
  TUN_LOCAL_ADDR="${TUN_LOCAL_ADDR%%/*}"
  TUN_REMOTE_ADDR="${TUN_REMOTE_ADDR%%/*}"
  ask TUN_IFACE "Network interface (blank = auto-detect)" ""
  local dev_def
  dev_def="dc$(printf '%s' "$SERVICE_NAME" | cksum | awk '{print $1}')"
  while true; do
    ask TUN_NAME "TUN device name (1-15 chars)" "$dev_def"
    [[ "$TUN_NAME" =~ ^[A-Za-z0-9_-]{1,15}$ ]] && break
    warn "Invalid TUN device name."
  done
  ask_num_range TUN_HEARTBEAT_SEC "Heartbeat interval (sec)" 10 1 60
  local min_idle=$((TUN_HEARTBEAT_SEC * 3)) def_idle=90
  [ "$def_idle" -lt "$min_idle" ] && def_idle="$min_idle"
  ask_num_range TUN_IDLE_TIMEOUT_SEC "Peer silence timeout (sec)" "$def_idle" "$min_idle" 3600
  local dcpi_yn="n"
  ask dcpi_yn "Enable DCPI (IPv4/proto58) (y/n)" "n"
  [ "$dcpi_yn" = "y" ] && TUN_DCPI="true" || TUN_DCPI="false"
  SPOOF_SRC_IP=""; SPOOF_DST_IP=""
  if [ "$TUN_DCPI" != "true" ]; then
    local sp="n"
    ask sp "Enable IP Spoof (y/n)" "n"
    if [ "$sp" = "y" ]; then
      ask SPOOF_SRC_IP "Spoof Source IP (optional)" ""
      ask SPOOF_DST_IP "Spoof Dest IP (optional)" ""
    fi
  fi
}

ask_ipx_settings() {
  local side="$1" m="" def_ip=""
  echo ""
  echo -e "  ${BOLD}${TRANSPORT} Encapsulation Settings:${NC}"
  echo "    1) udp   2) tcp   3) icmp   4) gre   5) ipip   6) bip   7) proto58"
  ask m "Mode" "1"
  IPX_PROTO58="false"
  case "$m" in
    2|tcp) IPX_MODE="tcp" ;;
    3|icmp) IPX_MODE="icmp" ;;
    4|gre) IPX_MODE="gre" ;;
    5|ipip) IPX_MODE="ipip" ;;
    6|bip) IPX_MODE="bip" ;;
    7|proto58) IPX_MODE="proto58"; IPX_PROTO58="true" ;;
    *) IPX_MODE="udp" ;;
  esac
  def_ip="$(detect_public_ip)"
  if [ "$side" = "server" ]; then
    ask IPX_LISTEN_IP "Listen IP" "${def_ip:-0.0.0.0}"
    IPX_DST_IP=""
  else
    IPX_LISTEN_IP="0.0.0.0"
    ask_required IPX_DST_IP "Server IP"
  fi
  SPOOF_SRC_IP=""; SPOOF_DST_IP=""
  local sp="n"
  ask sp "Enable IP Spoof (y/n)" "n"
  if [ "$sp" = "y" ]; then
    ask SPOOF_SRC_IP "Spoof Source IP (optional)" ""
    ask SPOOF_DST_IP "Spoof Dest IP (optional)" ""
  fi
}

ask_ports() {
  PORTS=()
  echo ""
  info "Port mappings: 8080 or 8080=80 (comma-separated). Blank to finish."
  local entry="" ptype="tcp" part b t proto
  while true; do
    ask entry "Port" ""
    [ -z "$entry" ] && break
    while true; do
      ask ptype "Type for '$entry' - tcp, udp, or both" "tcp"
      ptype="${ptype,,}"
      case "$ptype" in tcp|udp|both) break ;; *) warn "Enter tcp, udp or both." ;; esac
    done
    IFS=',' read -ra _parts <<< "$entry"
    for part in "${_parts[@]}"; do
      part="${part// /}"
      [ -z "$part" ] && continue
      if [[ "$part" == */* ]]; then
        proto="${part##*/}"; proto="${proto,,}"
        part="${part%/*}"
      else
        proto="$ptype"
      fi
      [ "$proto" = "any" ] && proto="both"
      if [[ "$part" == *=* ]]; then
        b="${part%%=*}"; t="${part#*=}"
      elif [[ "$part" == *:* ]]; then
        b="${part%%:*}"; t="${part#*:}"
      else
        b="$part"; t="$part"
      fi
      if ! [[ "$b" =~ ^[0-9]{1,5}$ && "$t" =~ ^[0-9]{1,5}$ ]] || (( b < 1 || b > 65535 || t < 1 || t > 65535 )); then
        warn "Invalid mapping: $part"
        continue
      fi
      PORTS+=("${proto}|0.0.0.0:${b}|127.0.0.1:${t}")
    done
  done
}

ask_socks5() {
  SOCKS5_ENABLED="false"; SOCKS5_BIND=""
  echo ""
  echo -e "  ${BOLD}Standalone SOCKS5 Proxy:${NC}"
  local yn="n"
  ask yn "Enable SOCKS5 proxy? (y/n)" "n"
  if [ "$yn" = "y" ]; then
    SOCKS5_ENABLED="true"
    ask SOCKS5_BIND "SOCKS5 bind address (keep 127.0.0.1 unless firewalled)" "127.0.0.1:6060"
  fi
}

virtual_ip_tool() {
  python3 -c '
import glob, ipaddress, json, sys
mode, directory, current = sys.argv[1:4]
nets, names = [], set()
for path in glob.glob(directory + "/*.json"):
    if path == current:
        continue
    try:
        with open(path, encoding="utf-8") as h:
            v = json.load(h).get("virtual_ip") or {}
        if v.get("enabled"):
            names.add(v.get("name") or "dcvip0")
            nets.append(ipaddress.ip_interface(v["local"]).network)
    except Exception:
        pass
if mode == "name":
    print(next("dcvip%d" % i for i in range(1000) if ("dcvip%d" % i) not in names))
elif mode == "free":
    print(next(i for i in range(256) if not any(ipaddress.ip_network("10.88.%d.0/30" % i).overlaps(n) for n in nets)))
else:
    try:
        local, peer = (ipaddress.ip_interface(a + "/30") for a in sys.argv[4:6])
        ok = (local.version == 4 and peer.version == 4 and local.network == peer.network and local.ip != peer.ip
              and all(i.ip.is_private and not i.ip.is_loopback and not i.ip.is_link_local
                      and i.ip not in (i.network.network_address, i.network.broadcast_address) for i in (local, peer)))
        if not ok: sys.exit(1)
        if any(local.network.overlaps(n) for n in nets): sys.exit(2)
    except ValueError:
        sys.exit(1)
' "$1" "$CONFIG_DIR" "$CONFIG_FILE" "${@:2}"
}

ask_virtual_ip() {
  local role="$1" free mine=1 other=2 rc=0 yn="n"
  VIP_ENABLED="false"; VIP_NAME=""; VIP_LOCAL=""; VIP_PEER=""
  [ "$TRANSPORT" = "tun" ] && return 0
  echo ""
  echo -e "  ${BOLD}Virtual IP (/30 private L3 link):${NC}"
  ask yn "Enable Virtual IP? (y/n)" "n"
  [ "$yn" = "y" ] || return 0
  [ "$role" = "server" ] || { mine=2; other=1; }
  free="$(virtual_ip_tool free)" || { err "No free /30 Virtual IP subnet found."; return 1; }
  info "Use the mirrored pair on the other server."
  while true; do
    ask VIP_LOCAL "Virtual IP of THIS server" "10.88.${free}.${mine}"
    ask VIP_PEER  "Virtual IP of the OTHER server" "10.88.${free}.${other}"
    VIP_LOCAL="${VIP_LOCAL%%/*}"; VIP_PEER="${VIP_PEER%%/*}"
    rc=0
    virtual_ip_tool check "$VIP_LOCAL" "$VIP_PEER" || rc=$?
    [ "$rc" -eq 0 ] && break
    if [ "$rc" -eq 2 ]; then
      warn "That subnet overlaps another tunnel on this server."
    else
      warn "Enter two host IPs from the same private /30 (e.g. 10.88.0.1 and 10.88.0.2)."
    fi
  done
  VIP_NAME="$(virtual_ip_tool name)"
  VIP_ENABLED="true"
}

show_firewall_note() {
  local port="$1" lane knock
  if [ $((port + 256)) -le 65535 ]; then lane=$((port + 256)); else lane=$((port - 257)); fi
  knock=$((port + 10000)); [ "$knock" -gt 65535 ] && knock=$((port - 1000))
  case "$TRANSPORT" in
    tcp|ws|wss|http|https|dc6) info "Firewall: TCP ${port}." ;;
    xhttp|xhttps) [ "$XHTTP_CDN" = "true" ] || info "Firewall: TCP ${port}." ;;
    quantum+) warn "Firewall: UDP ${port}, UDP ${knock} (knock) and TCP ${lane} (lane)." ;;
    quantum)  warn "Firewall: UDP/TCP ${port}..$((port + 255 > 65535 ? 65535 : port + 255)) and TCP ${lane} (lane)." ;;
    nova)     warn "Firewall: UDP ${port}." ;;
    rawmux)   warn "Firewall: UDP ${port} and UDP ${knock} (knock)." ;;
    dc-game)  warn "Firewall: UDP ${port} bidirectional." ;;
    tun)      info "Firewall: ${TUN_PROFILE} (port ${TUN_L4_PORT:-none})." ;;
  esac
}

write_json_config() {
  local role="$1"
  install -d -m 0700 "${CONFIG_DIR}"
  [ -f "$CONFIG_FILE" ] && cp -p "$CONFIG_FILE" "${CONFIG_FILE}.prev"
  local joined_ports=""
  if [ "${#PORTS[@]}" -gt 0 ]; then
    joined_ports="$(printf '%s\n' "${PORTS[@]}")"
  fi
  DC_ROLE="$role" \
  DC_TRANSPORT="$TRANSPORT" \
  DC_PSK="$PSK" \
  DC_PROFILE_ID="$PAIR_PROFILE_ID" \
  DC_PORT="${PORT:-8443}" \
  DC_SERVER_ADDR="${SERVER_ADDR:-}" \
  DC_IPV6="${DC6_IPV6:-}" \
  DC_POOL="${CLIENT_CONN_POOL:-6}" \
  DC_CERT="${CERT_FILE:-}" \
  DC_KEY="${KEY_FILE:-}" \
  DC_WS_PATH="${WS_PATH:-/ws}" \
  DC_HTTP_DOMAIN="${HTTP_DOMAIN:-www.google.com}" \
  DC_HTTP_PATH="${HTTP_PATH:-/search}" \
  DC_XHTTP_PATH="${XHTTP_PATH:-/api/v2}" \
  DC_XHTTP_MODE="${XHTTP_MODE:-auto}" \
  DC_XHTTP_CDN="${XHTTP_CDN:-false}" \
  DC_XHTTP_CDN_HOST="${XHTTP_CDN_HOST:-}" \
  DC_XHTTP_CDN_PORT="${XHTTP_CDN_PORT:-443}" \
  DC_XHTTP_CDN_IPS="${XHTTP_CDN_IPS:-}" \
  DC_XHTTP_ORIGIN_PORT="${XHTTP_ORIGIN_PORT:-8443}" \
  DC_XHTTP_INSECURE="${XHTTP_INSECURE:-true}" \
  DC_XHTTP_PEER_IP="${XHTTP_PEER_IP:-}" \
  DC_XHTTP_PUBLIC_IP="${XHTTP_PUBLIC_IP:-}" \
  DC_XHTTP_CDN_POOL="${XHTTP_CDN_POOL:-6}" \
  DC_QM_MTU="${QM_MTU:-1350}" \
  DC_QM_BLOCK="${QM_BLOCK:-salsa20}" \
  DC_QM_PROFILE="${QM_PROFILE:-}" \
  DC_QM_IFACE="${QM_IFACE:-}" \
  DC_TUN_PROFILE="${TUN_PROFILE:-udp}" \
  DC_TUN_L4_PORT="${TUN_L4_PORT:-8443}" \
  DC_TUN_LOCAL_IP="${TUN_LOCAL_IP:-}" \
  DC_TUN_PEER_IP="${TUN_PEER_IP:-}" \
  DC_TUN_LOCAL_ADDR="${TUN_LOCAL_ADDR:-10.0.0.1}" \
  DC_TUN_REMOTE_ADDR="${TUN_REMOTE_ADDR:-10.0.0.2}" \
  DC_TUN_IFACE="${TUN_IFACE:-}" \
  DC_TUN_NAME="${TUN_NAME:-dagger0}" \
  DC_TUN_HB="${TUN_HEARTBEAT_SEC:-10}" \
  DC_TUN_IDLE="${TUN_IDLE_TIMEOUT_SEC:-90}" \
  DC_TUN_DCPI="${TUN_DCPI:-false}" \
  DC_IPX_MODE="${IPX_MODE:-udp}" \
  DC_IPX_PROTO58="${IPX_PROTO58:-false}" \
  DC_IPX_LISTEN_IP="${IPX_LISTEN_IP:-0.0.0.0}" \
  DC_IPX_DST_IP="${IPX_DST_IP:-}" \
  DC_SPOOF_SRC="${SPOOF_SRC_IP:-}" \
  DC_SPOOF_DST="${SPOOF_DST_IP:-}" \
  DC_LISTENER_SPOOF="${LISTENER_SPOOF_IP:-}" \
  DC_LISTENER_REAL="${LISTENER_REAL_IP:-}" \
  DC_PATH_SPOOF="${PATH_SERVER_SPOOF:-}" \
  DC_DCGAME_PEER="${DCGAME_PEER:-}" \
  DC_SOCKS5_ENABLED="${SOCKS5_ENABLED:-false}" \
  DC_SOCKS5_BIND="${SOCKS5_BIND:-}" \
  DC_VIP_ENABLED="${VIP_ENABLED:-false}" \
  DC_VIP_NAME="${VIP_NAME:-dcvip0}" \
  DC_VIP_LOCAL="${VIP_LOCAL:-}" \
  DC_VIP_PEER="${VIP_PEER:-}" \
  DC_PORTS="$joined_ports" \
  python3 - "$CONFIG_FILE" <<'PY'
import json, os, sys
e = os.environ
role = e["DC_ROLE"]
tr = e["DC_TRANSPORT"]
doc = {
    "mode": role,
    "transport": tr,
    "psk": e["DC_PSK"],
    "log_level": "info",
    "profile_id": e["DC_PROFILE_ID"] or "default",
}
if e["DC_CERT"] and e["DC_KEY"] and tr in ("xhttps",):
    doc["cert_file"] = e["DC_CERT"]
    doc["key_file"] = e["DC_KEY"]

if role == "server":
    maps = []
    for line in e["DC_PORTS"].splitlines():
        line = line.strip()
        if not line: continue
        ptype, bind, target = line.split("|", 2)
        maps.append({"type": ptype, "bind": bind, "target": target})
    addr = f"0.0.0.0:{e['DC_PORT']}"
    if tr == "dc6" and e["DC_IPV6"]:
        addr = f"[{e['DC_IPV6'].strip('[]')}]:{e['DC_PORT']}"
    ln = {"addr": addr, "maps": maps}
    if tr not in ("xhttp", "xhttps"):
        ln["transport"] = tr
    if e["DC_CERT"] and e["DC_KEY"] and tr in ("wss", "https"):
        ln["cert_file"] = e["DC_CERT"]
        ln["key_file"] = e["DC_KEY"]
    if tr == "xhttps" and e["DC_XHTTP_CDN"] == "true":
        ln["connection_pool"] = int(e["DC_XHTTP_CDN_POOL"])
        ln["peer_ips"] = [x.strip() for x in e["DC_XHTTP_PEER_IP"].split(",") if x.strip()]
    if e["DC_LISTENER_SPOOF"]:
        ln["client_spoof_ip"] = e["DC_LISTENER_SPOOF"]
    if e["DC_LISTENER_REAL"]:
        ln["client_real_ip"] = e["DC_LISTENER_REAL"]
    doc["listeners"] = [ln]
    doc["socks5"] = {"enabled": e["DC_SOCKS5_ENABLED"] == "true", "bind": e["DC_SOCKS5_BIND"]}
else:
    p = {"addr": e["DC_SERVER_ADDR"], "retry_interval": 3, "dial_timeout": 30 if tr == "tun" else 10}
    if tr not in ("xhttp", "xhttps"):
        p["transport"] = tr
    if tr == "dc6" and e["DC_IPV6"]:
        p["ipv6_addr"] = f"[{e['DC_IPV6'].strip('[]')}]:{e['DC_PORT']}"
    if tr == "xhttps" and e["DC_XHTTP_CDN"] == "true":
        server_ip = e["DC_SERVER_ADDR"].split(":")[0]
        p["peer_ips"] = [server_ip] if server_ip else []
        if e["DC_XHTTP_PUBLIC_IP"]:
            p["public_ip"] = e["DC_XHTTP_PUBLIC_IP"]
    elif tr != "tun":
        p["connection_pool"] = int(e["DC_POOL"])
    if e["DC_PATH_SPOOF"]:
        p["server_spoof_ip"] = e["DC_PATH_SPOOF"]
    doc["paths"] = [p]

if tr in ("ws", "wss"):
    doc["ws_settings"] = {"path": e["DC_WS_PATH"]}
elif tr in ("http", "https"):
    doc["http_settings"] = {"fake_domain": e["DC_HTTP_DOMAIN"], "path": e["DC_HTTP_PATH"]}
elif tr in ("xhttp", "xhttps"):
    cdn = e["DC_XHTTP_CDN"] == "true"
    xh = {
        "path": e["DC_XHTTP_PATH"],
        "mode": e["DC_XHTTP_MODE"],
        "up_max_bytes": 65536,
        "up_concurrency": 8 if cdn else 2,
        "buffer_bytes": 32768,
        "separate_conns": True,
        "probe_ms": 8000,
        "socket_buf_bytes": 131072,
        "allow_insecure_tls": e["DC_XHTTP_INSECURE"] == "true",
    }
    if cdn:
        if role == "server":
            xh["cdn"] = {
                "enabled": True,
                "host": e["DC_XHTTP_CDN_HOST"],
                "port": int(e["DC_XHTTP_CDN_PORT"]),
                "edge_ips": [x.strip() for x in e["DC_XHTTP_CDN_IPS"].split(",") if x.strip()],
            }
        else:
            xh["cdn"] = {"enabled": True, "origin_bind": f"0.0.0.0:{e['DC_XHTTP_ORIGIN_PORT']}"}
    doc["xhttp"] = xh
elif tr == "quantum":
    q = {"mtu": int(e["DC_QM_MTU"]), "block": e["DC_QM_BLOCK"]}
    if e["DC_QM_PROFILE"]:
        q["profile"] = e["DC_QM_PROFILE"]
    if e["DC_QM_IFACE"]:
        q["interface"] = e["DC_QM_IFACE"]
    doc["quantum"] = q
    if e["DC_SPOOF_SRC"] or e["DC_SPOOF_DST"]:
        doc["ipx"] = {"spoof_src_ip": e["DC_SPOOF_SRC"], "spoof_dst_ip": e["DC_SPOOF_DST"]}
elif tr == "tun":
    doc["tun"] = {
        "encapsulation": "ipx",
        "name": e["DC_TUN_NAME"],
        "local_addr": e["DC_TUN_LOCAL_ADDR"],
        "remote_addr": e["DC_TUN_REMOTE_ADDR"],
        "encrypt": True,
        "heartbeat_sec": int(e["DC_TUN_HB"]),
        "idle_timeout_sec": int(e["DC_TUN_IDLE"]),
    }
    ipx = {
        "mode": role,
        "profile": e["DC_TUN_PROFILE"],
        "listen_ip": e["DC_TUN_LOCAL_IP"],
        "dst_ip": e["DC_TUN_PEER_IP"],
        "sock_buf": 0,
    }
    if e["DC_TUN_PROFILE"] in ("tcp", "udp"):
        ipx["l4_port"] = int(e["DC_TUN_L4_PORT"])
    if e["DC_TUN_IFACE"]:
        ipx["interface"] = e["DC_TUN_IFACE"]
    if e["DC_TUN_DCPI"] == "true":
        ipx["dcpi_mode"] = True
    if e["DC_SPOOF_SRC"]:
        ipx["spoof_src_ip"] = e["DC_SPOOF_SRC"]
    if e["DC_SPOOF_DST"]:
        ipx["spoof_dst_ip"] = e["DC_SPOOF_DST"]
    doc["ipx"] = ipx
elif tr in ("ipx", "dcpi"):
    doc["ipx"] = {
        "mode": e["DC_IPX_MODE"],
        "proto58": e["DC_IPX_PROTO58"] == "true",
        "dcpi_mode": tr == "dcpi",
        "l4_port": int(e["DC_PORT"]),
        "listen_ip": e["DC_IPX_LISTEN_IP"],
        "dst_ip": e["DC_IPX_DST_IP"],
        "spoof_src_ip": e["DC_SPOOF_SRC"],
        "spoof_dst_ip": e["DC_SPOOF_DST"],
    }
elif tr == "dc-game":
    doc["dc_game"] = {"bind": f"0.0.0.0:{e['DC_PORT']}", "peer_addr": e["DC_DCGAME_PEER"]}

if e["DC_VIP_ENABLED"] == "true":
    doc["virtual_ip"] = {
        "enabled": True,
        "name": e["DC_VIP_NAME"],
        "local": e["DC_VIP_LOCAL"] + "/30",
        "peer": e["DC_VIP_PEER"] + "/30",
        "mtu": 1280,
    }

tmp = sys.argv[1] + ".tmp"
with open(os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
    json.dump(doc, f, indent=2)
    f.write("\n")
os.replace(tmp, sys.argv[1])
PY
  chmod 0600 "$CONFIG_FILE"
  if ! "${BIN_TARGET}" -c "${CONFIG_FILE}" -check; then
    [ -f "${CONFIG_FILE}.prev" ] && mv -f "${CONFIG_FILE}.prev" "$CONFIG_FILE"
    err "Config validation failed; previous config restored."
    return 1
  fi
  rm -f "${CONFIG_FILE}.prev"
  ok "Config written & verified: ${CONFIG_FILE}"
}

reset_wizard_vars() {
  PORT="8443"; SERVER_ADDR=""; DC6_IPV6=""; CLIENT_CONN_POOL="6"
  CERT_FILE=""; KEY_FILE=""; SSL_MODE=""; DOMAIN=""
  WS_PATH="/ws"; HTTP_DOMAIN="www.google.com"; HTTP_PATH="/search"
  XHTTP_PATH="/api/v2"; XHTTP_MODE="auto"; XHTTP_CDN="false"; XHTTP_CDN_HOST=""; XHTTP_CDN_PORT="443"
  XHTTP_CDN_IPS=""; XHTTP_INSECURE="true"; XHTTP_ORIGIN_PORT="8443"; XHTTP_PEER_IP=""; XHTTP_PUBLIC_IP=""; XHTTP_CDN_POOL="6"
  QM_MTU="1350"; QM_BLOCK="salsa20"; QM_PROFILE=""; QM_IFACE=""
  TUN_PROFILE="udp"; TUN_L4_PORT="8443"; TUN_LOCAL_IP=""; TUN_PEER_IP=""; TUN_LOCAL_ADDR="10.0.0.1"; TUN_REMOTE_ADDR="10.0.0.2"
  TUN_IFACE=""; TUN_NAME="dagger0"; TUN_HEARTBEAT_SEC="10"; TUN_IDLE_TIMEOUT_SEC="90"; TUN_DCPI="false"
  IPX_MODE="udp"; IPX_PROTO58="false"; IPX_LISTEN_IP=""; IPX_DST_IP=""
  SPOOF_SRC_IP=""; SPOOF_DST_IP=""; LISTENER_SPOOF_IP=""; LISTENER_REAL_IP=""; PATH_SERVER_SPOOF=""
  DCGAME_PEER=""; SOCKS5_ENABLED="false"; SOCKS5_BIND=""; VIP_ENABLED="false"; VIP_NAME=""; VIP_LOCAL=""; VIP_PEER=""
  PORTS=()
}

wizard_server() {
  require_root
  ensure_binary_present
  hr "Install Server (Iran)"
  reset_wizard_vars
  ask_service_name
  ask_pair_profile_id
  ask_transport

  if [ "$TRANSPORT" = "tun" ]; then
    PORT="8443"
  elif [ "$TRANSPORT" != "xhttp" ] && [ "$TRANSPORT" != "xhttps" ]; then
    ask_num_range PORT "Listen port" 8443 1 65535
  fi

  ask_psk server

  case "$TRANSPORT" in
    dc6)
      while true; do
        ask DC6_IPV6 "Local IPv6 to listen on (:: = all IPv6)" "::"
        DC6_IPV6="${DC6_IPV6#[}"; DC6_IPV6="${DC6_IPV6%]}"
        [ "$DC6_IPV6" = "::" ] || validate_ipv6 "$DC6_IPV6" && break
        warn "Enter a valid IPv6 address or ::"
      done
      ;;
    ws|wss) ask WS_PATH "WebSocket path" "/ws" ;;
    http|https)
      ask HTTP_DOMAIN "Fake domain (e.g. www.google.com)" "www.google.com"
      ask HTTP_PATH   "Fake path   (e.g. /search)" "/search"
      ;;
    xhttp|xhttps)
      ask_xhttp server
      if [ "$TRANSPORT" = "xhttps" ]; then
        ask_xhttp_cdn server
      fi
      if [ "$XHTTP_CDN" = "true" ]; then
        PORT="$XHTTP_CDN_PORT"
      else
        ask_num_range PORT "Listen port" 8443 1 65535
      fi
      ;;
    quantum) ask_quantum_settings server ;;
    tun) ask_tun_settings server; PORT="$TUN_L4_PORT" ;;
    ipx|dcpi) ask_ipx_settings server ;;
    dc-game) ask_required DCGAME_PEER "Peer Foreign IP:Port (e.g. 1.2.3.4:${PORT})" ;;
  esac

  if [ "$TRANSPORT" = "wss" ] || [ "$TRANSPORT" = "https" ] || { [ "$TRANSPORT" = "xhttps" ] && [ "$XHTTP_CDN" != "true" ]; }; then
    ask_ssl_cert
  fi

  ask_ports
  ask_socks5
  ask_virtual_ip server

  write_json_config server
  write_systemd_unit
  start_service
  show_firewall_note "$PORT"
}

wizard_client() {
  require_root
  ensure_binary_present
  hr "Install Client (Foreign)"
  reset_wizard_vars
  ask_service_name
  ask_pair_profile_id
  ask_transport

  if [ "$TRANSPORT" != "tun" ] && [ "$TRANSPORT" != "xhttp" ] && [ "$TRANSPORT" != "xhttps" ]; then
    ask_connection_pool_val
    while true; do
      ask_required SERVER_ADDR "Server IPv4:port (e.g. 1.2.3.4:8443)"
      local sip="${SERVER_ADDR%%:*}" sport="${SERVER_ADDR##*:}"
      if validate_ip "$sip" && [[ "$sport" =~ ^[0-9]{1,5}$ ]] && (( sport >= 1 && sport <= 65535 )); then
        PORT="$sport"
        break
      fi
      warn "Use valid IPv4:port."
    done
  fi

  ask_psk client

  case "$TRANSPORT" in
    dc6)
      while true; do
        ask_required DC6_IPV6 "Server IPv6 (address only, no port)"
        DC6_IPV6="${DC6_IPV6#[}"; DC6_IPV6="${DC6_IPV6%]}"
        validate_ipv6 "$DC6_IPV6" && break
        warn "Enter a valid unicast IPv6 address."
      done
      ;;
    ws|wss) ask WS_PATH "WebSocket path (must match server)" "/ws" ;;
    http|https)
      ask HTTP_DOMAIN "Fake domain (must match server)" "www.google.com"
      ask HTTP_PATH   "Fake path   (must match server)" "/search"
      ;;
    xhttp|xhttps)
      ask_xhttp client
      [ "$TRANSPORT" = "xhttps" ] && ask_xhttp_cdn client
      if [ "$XHTTP_CDN" = "true" ]; then
        local sip=""
        while true; do
          ask_required sip "Iran Server public IPv4"
          validate_ip "$sip" && break
          warn "Invalid IPv4."
        done
        PORT="$XHTTP_ORIGIN_PORT"
        SERVER_ADDR="${sip}:${XHTTP_ORIGIN_PORT}"
        CLIENT_CONN_POOL=6
        ask_ssl_cert
      else
        ask_connection_pool_val
        while true; do
          ask_required SERVER_ADDR "Server IPv4:port"
          local sip="${SERVER_ADDR%%:*}" sport="${SERVER_ADDR##*:}"
          if validate_ip "$sip" && [[ "$sport" =~ ^[0-9]{1,5}$ ]] && (( sport >= 1 && sport <= 65535 )); then
            PORT="$sport"
            break
          fi
          warn "Use valid IPv4:port."
        done
      fi
      ;;
    quantum) ask_quantum_settings client ;;
    tun)
      ask_tun_settings client
      PORT="$TUN_L4_PORT"
      SERVER_ADDR="${TUN_PEER_IP}:${TUN_L4_PORT}"
      ;;
    ipx|dcpi) ask_ipx_settings client ;;
    dc-game) DCGAME_PEER="$SERVER_ADDR" ;;
  esac

  ask_virtual_ip client

  write_json_config client
  write_systemd_unit
  start_service
  show_firewall_note "$PORT"
}

ask_connection_pool_val() {
  ask_num_range CLIENT_CONN_POOL "Minimum connections per path" 6 1 64
}

show_status() {
  hr "Service Status"
  mapfile -t SERVICES < <(list_services)
  if [ "${#SERVICES[@]}" -eq 0 ]; then
    warn "No DaggerConnect services found."
    return 0
  fi
  local svc
  for svc in "${SERVICES[@]}"; do
    echo -e "${BOLD}${svc}${NC}"
    systemctl status "$svc" --no-pager --lines=5 2>/dev/null || true
    echo ""
  done
}

service_control() {
  hr "Service Control"
  pick_service "Manage" || return 0
  local svc="$PICKED_SVC" st="" act=""
  systemctl is-active --quiet "$svc" && st="${GREEN}running${NC}" || st="${RED}stopped${NC}"
  echo -e "  Selected: ${BOLD}${svc}${NC}  [${st}]"
  echo ""
  echo "  1) Restart"
  echo "  2) Stop"
  echo "  3) Start"
  echo "  4) Status"
  echo "  0) Back"
  echo ""
  ask act "Action" "1"
  case "$act" in
    1) systemctl restart "$svc"; sleep 2; systemctl is-active --quiet "$svc" && ok "Running." || warn "Failed to start." ;;
    2) systemctl stop "$svc" && ok "Stopped." || warn "Stop failed." ;;
    3) systemctl start "$svc"; sleep 2; systemctl is-active --quiet "$svc" && ok "Running." || warn "Failed to start." ;;
    4) systemctl status "$svc" --no-pager --lines=10 || true ;;
    0|"") return 0 ;;
    *) warn "Invalid choice." ;;
  esac
}

edit_config() {
  hr "Edit Config"
  pick_service "Edit config for" || return 0
  local svc="${PICKED_SVC%.service}" cfg="" ed="${EDITOR:-}"
  cfg="$(find_service_config "$svc")" || { warn "No config file found for ${svc}."; return 0; }
  if [ -z "$ed" ]; then
    for cand in nano vim vi; do
      command -v "$cand" >/dev/null 2>&1 && { ed="$cand"; break; }
    done
  fi
  [ -n "$ed" ] || { warn "No editor (nano/vim/vi) installed."; return 0; }
  cp -p "$cfg" "${cfg}.bak" && info "Backup saved: ${cfg}.bak"
  "$ed" "$cfg"
  if ! "${BIN_TARGET}" -c "$cfg" -check; then
    warn "Config validation (-check) failed!"
    local rev="y"
    ask rev "Restore backup? (y/n)" "y"
    if [ "$rev" = "y" ]; then
      cp -p "${cfg}.bak" "$cfg" && ok "Backup restored."
    fi
    return 0
  fi
  local dorestart="y"
  ask dorestart "Restart ${svc} to apply changes? (y/n)" "y"
  if [ "$dorestart" = "y" ]; then
    systemctl restart "$svc"
    sleep 2
    if systemctl is-active --quiet "$svc"; then
      ok "Running with new config."
    else
      warn "Service failed to start."
      local rev="y"
      ask rev "Restore backup and restart? (y/n)" "y"
      if [ "$rev" = "y" ]; then
        cp -p "${cfg}.bak" "$cfg" && systemctl restart "$svc" && ok "Reverted."
      fi
    fi
  fi
}

show_logs() {
  hr "Recent Logs"
  pick_service "Logs for" || return 0
  journalctl -u "$PICKED_SVC" -n 80 --no-pager || true
}

show_logs_live() {
  hr "Live Logs"
  pick_service "Follow logs for" || return 0
  info "Following ${PICKED_SVC} — press Ctrl+C to return."
  trap ' ' INT
  journalctl -u "$PICKED_SVC" -n 40 -f --no-pager || true
  trap - INT
}

uninstall_menu() {
  hr "Remove"
  mapfile -t SERVICES < <(list_services)
  if [ "${#SERVICES[@]}" -eq 0 ]; then
    warn "No DaggerConnect services found."
    return 0
  fi
  echo "  Installed services:"
  local i
  for i in "${!SERVICES[@]}"; do
    echo "    $((i + 1))) ${SERVICES[$i]}"
  done
  echo "    a) Remove ALL"
  echo ""
  local idx="" targets=() confirm="no"
  ask idx "Select number (or a)" ""
  if [ "$idx" = "a" ]; then
    targets=("${SERVICES[@]}")
  elif [[ "$idx" =~ ^[0-9]{1,9}$ ]] && (( 10#$idx >= 1 && 10#$idx <= ${#SERVICES[@]} )); then
    targets=("${SERVICES[$((10#$idx - 1))]}")
  else
    warn "Invalid selection."
    return 0
  fi
  warn "Will stop and remove: ${targets[*]}"
  ask confirm "Confirm? (yes/no)" "no"
  [ "$confirm" = "yes" ] || { info "Cancelled."; return 0; }

  local svc sname
  for svc in "${targets[@]}"; do
    sname="${svc%.service}"
    systemctl stop "$sname" 2>/dev/null || true
    systemctl disable "$sname" 2>/dev/null || true
    rm -f "/etc/systemd/system/${sname}.service"
    rm -f "${CONFIG_DIR}/${sname}.json" "${CONFIG_DIR}/${sname}.yaml" \
          "${CONFIG_DIR}/${sname}.json.bak" "${CONFIG_DIR}/${sname}.yaml.bak" \
          "${CONFIG_DIR}/${sname}.json.prev" "${CONFIG_DIR}/${sname}.yaml.prev"
    rm -f "${TLS_DIR}/${sname}.crt" "${TLS_DIR}/${sname}.key"
    rm -f "/etc/letsencrypt/renewal-hooks/deploy/daggerconnect-${sname}.sh" 2>/dev/null || true
    ok "Removed service: ${sname}"
  done
  systemctl daemon-reload
  [ -d "$CONFIG_DIR" ] && [ -z "$(ls -A "$CONFIG_DIR")" ] && rmdir "$CONFIG_DIR" || true
  rmdir "$TLS_DIR" /etc/daggerconnect 2>/dev/null || true
}

validate_config_menu() {
  hr "Validate Config (-check)"
  ensure_binary_present
  pick_service "Validate config for" || return 0
  local cfg=""
  cfg="$(find_service_config "$PICKED_SVC")" || { warn "Config file not found."; return 0; }
  "${BIN_TARGET}" -c "$cfg" -check
}

update_binary_menu() {
  hr "Install / Update Binary"
  ensure_deps
  install_binary ""
  mapfile -t SERVICES < <(list_services)
  local running=() svc
  for svc in "${SERVICES[@]}"; do
    systemctl is-active --quiet "$svc" 2>/dev/null && running+=("$svc")
  done
  if [ "${#running[@]}" -gt 0 ]; then
    local yn="y"
    ask yn "Restart running services (${running[*]})? (y/n)" "y"
    if [ "$yn" = "y" ]; then
      for svc in "${running[@]}"; do
        systemctl restart "$svc"
      done
      ok "Restarted running services."
    fi
  fi
}

linktest_menu() {
  hr "Link Tester (TCP + UDP + ICMP Probe on port 20000)"
  echo "    1) Server (listen for probe)"
  echo "    2) Client (probe Server IPv4)"
  echo "    0) Back"
  echo ""
  local c="" peer=""
  ask c "Choice" ""
  case "$c" in
    1)
      info "Listening for TCP & UDP probes on port 20000 (Ctrl+C to stop)..."
      python3 - <<'PY'
import socket, threading
ts = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
ts.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
ts.bind(("0.0.0.0", 20000))
ts.listen(16)
us = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
us.bind(("0.0.0.0", 20000))
def serve_tcp():
    while True:
        conn, _ = ts.accept()
        threading.Thread(target=lambda c: (c.sendall(c.recv(65536)), c.close()), args=(conn,), daemon=True).start()
threading.Thread(target=serve_tcp, daemon=True).start()
try:
    while True:
        d, a = us.recvfrom(65536)
        us.sendto(d, a)
except KeyboardInterrupt:
    pass
PY
      ;;
    2)
      while true; do
        ask_required peer "Server public IPv4"
        validate_ip "$peer" && break
        warn "Invalid IPv4."
      done
      python3 - "$peer" <<'PY'
import os, socket, subprocess, sys, time
peer = sys.argv[1]
tcp_ok, udp_ok = False, False
try:
    t0 = time.time()
    s = socket.create_connection((peer, 20000), timeout=5)
    p = os.urandom(4096)
    s.sendall(p)
    got = s.recv(4096)
    s.close()
    tcp_ok = len(got) == len(p)
    print(f"  TCP 20000: {'OK' if tcp_ok else 'FAIL'} ({round((time.time()-t0)*1000,1)} ms)")
except Exception as e:
    print(f"  TCP 20000: FAIL ({e})")
try:
    t0 = time.time()
    u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    u.settimeout(4)
    p = os.urandom(512)
    u.sendto(p, (peer, 20000))
    got, _ = u.recvfrom(2048)
    u.close()
    udp_ok = got == p
    print(f"  UDP 20000: {'OK' if udp_ok else 'FAIL'} ({round((time.time()-t0)*1000,1)} ms)")
except Exception as e:
    print(f"  UDP 20000: FAIL ({e})")
subprocess.run(["ping", "-c", "3", "-W", "2", peer], check=False)
if udp_ok and tcp_ok:
    print("  RECOMMENDED: nova, quantum+, quantum, or xhttps/wss")
elif tcp_ok:
    print("  RECOMMENDED: xhttps, wss, https, or tcp (UDP filtered)")
else:
    print("  RECOMMENDED: xhttps (Cloudflare CDN) or tun/ipx (icmp/gre/proto58)")
PY
      ;;
    0|"") return 0 ;;
    *) warn "Invalid choice." ;;
  esac
}

run_action() {
  ( "$@" ) || true
}

interactive_menu() {
  require_root
  ensure_deps
  while true; do
    echo ""
    echo -e "${BOLD}${CYAN}==========================================${NC}"
    echo -e "${BOLD}  DaggerConnect 5.0 Control Panel${NC}"
    echo -e "${BOLD}${CYAN}==========================================${NC}"
    echo -e "  ${BOLD}Install${NC}"
    echo "    1)  Install Server"
    echo "    2)  Install Client"
    echo ""
    echo -e "  ${BOLD}Manage${NC}"
    echo "    3)  Service Status"
    echo "    4)  Service Control"
    echo "    5)  Edit Config"
    echo ""
    echo -e "  ${BOLD}Logs${NC}"
    echo "    6)  Recent Logs"
    echo "    7)  Live Logs"
    echo ""
    echo -e "  ${BOLD}Diagnose${NC}"
    echo "   11)  Tester (TCP/UDP/ICMP link check)"
    echo ""
    echo -e "  ${BOLD}Other${NC}"
    echo "    8)  Remove"
    echo "    9)  Validate Config (-check)"
    echo "   10)  Install / Update Binary"
    echo "    0)  Exit"
    echo ""
    local choice=""
    ask choice "Choice" "" || exit 0
    case "$choice" in
      1) run_action wizard_server ;;
      2) run_action wizard_client ;;
      3) run_action show_status ;;
      4) run_action service_control ;;
      5) run_action edit_config ;;
      6) run_action show_logs ;;
      7) run_action show_logs_live ;;
      8) run_action uninstall_menu ;;
      9) run_action validate_config_menu ;;
      10) run_action update_binary_menu ;;
      11) run_action linktest_menu ;;
      0|q|exit) exit 0 ;;
      *) warn "Invalid choice: ${choice}" ;;
    esac
  done
}

cmd="${1:-menu}"
shift || true

case "$cmd" in
  menu|wizard) interactive_menu ;;
  install)
    require_root
    src_bin=""
    while [ "$#" -gt 0 ]; do
      case "$1" in
        --bin) src_bin="${2:-}"; shift 2 ;;
        *) err "Unknown option: $1"; exit 1 ;;
      esac
    done
    ensure_deps
    install_binary "$src_bin"
    set_service_paths "daggerconnect" "yaml"
    write_systemd_unit
    ;;
  server|client)
    require_root
    if [ "${1:-}" = "--interactive" ] || [ "${1:-}" = "-i" ]; then
      if [ "$cmd" = "server" ]; then wizard_server; else wizard_client; fi
    else
      generate_quick_config "$cmd"
    fi
    ;;
  status)
    systemctl status "${SERVICE_NAME}" --no-pager || true
    ;;
  logs)
    journalctl -u "${SERVICE_NAME}" -f
    ;;
  uninstall)
    require_root
    if command -v systemctl >/dev/null 2>&1; then
      systemctl stop "${SERVICE_NAME}" >/dev/null 2>&1 || true
      systemctl disable "${SERVICE_NAME}" >/dev/null 2>&1 || true
    fi
    rm -f "${SERVICE_FILE}" "${BIN_TARGET}"
    command -v systemctl >/dev/null 2>&1 && systemctl daemon-reload || true
    ok "Removed binary and systemd service (configs kept in ${CONFIG_DIR})."
    ;;
  -h|--help|help) usage ;;
  *) usage >&2; exit 1 ;;
esac
