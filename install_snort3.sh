#!/bin/bash

# =============================================================================
#  Snort 3 - Automated Installation Script for Ubuntu Server
#  Usage: sudo bash install_snort3.sh
# =============================================================================

set -e  # Exit immediately on error

# ─────────────────────────────────────────────
#  Colors & Logging
# ─────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
CYAN='\033[0;36m'
BOLD='\033[1m'
NC='\033[0m' # No Color

log()     { echo -e "${GREEN}[✔] $1${NC}"; }
warn()    { echo -e "${YELLOW}[⚠] $1${NC}"; }
error()   { echo -e "${RED}[✘] $1${NC}"; exit 1; }
section() { echo -e "\n${CYAN}${BOLD}━━━ $1 ━━━${NC}\n"; }
info()    { echo -e "${BOLD}[i] $1${NC}"; }

# ─────────────────────────────────────────────
#  Root Check
# ─────────────────────────────────────────────
if [[ $EUID -ne 0 ]]; then
  error "This script must be run as root. Use: sudo bash install_snort3.sh"
fi

# ─────────────────────────────────────────────
#  Configuration - Edit These if Needed
# ─────────────────────────────────────────────
SNORT_PREFIX="/usr/local"
SNORT_CONF_DIR="/usr/local/etc/snort"
SNORT_RULES_DIR="/usr/local/etc/snort/rules"
SNORT_LOG_DIR="/var/log/snort"
BUILD_DIR="/tmp/snort_build"
HOME_NET="192.168.1.0/24"       # <<< Change to your actual subnet

# Auto-detect primary network interface
IFACE=$(ip route | grep default | awk '{print $5}' | head -n1)
if [[ -z "$IFACE" ]]; then
  warn "Could not auto-detect network interface. Defaulting to 'eth0'."
  IFACE="eth0"
fi

# ─────────────────────────────────────────────
#  Banner
# ─────────────────────────────────────────────
clear
echo -e "${CYAN}${BOLD}"
echo "  ╔══════════════════════════════════════════════╗"
echo "  ║       Snort 3 Automated Installer            ║"
echo "  ║       Ubuntu Server Edition                  ║"
echo "  ╚══════════════════════════════════════════════╝"
echo -e "${NC}"
info "Detected Interface : ${IFACE}"
info "Home Network       : ${HOME_NET}"
info "Install Prefix     : ${SNORT_PREFIX}"
info "Build Directory    : ${BUILD_DIR}"
echo ""
read -rp "$(echo -e "${YELLOW}Proceed with installation? [y/N]: ${NC}")" CONFIRM
[[ "$CONFIRM" =~ ^[Yy]$ ]] || { echo "Aborted."; exit 0; }

mkdir -p "$BUILD_DIR"

# ─────────────────────────────────────────────
#  STEP 1: System Update
# ─────────────────────────────────────────────
section "STEP 1: Updating System"
apt-get update -y && apt-get upgrade -y
log "System updated."

# ─────────────────────────────────────────────
#  STEP 2: Install Dependencies
# ─────────────────────────────────────────────
section "STEP 2: Installing Dependencies"
apt-get install -y \
  build-essential autotools-dev libdumbnet-dev libluajit-5.1-dev \
  libpcap-dev zlib1g-dev pkg-config libhwloc-dev cmake liblzma-dev \
  openssl libssl-dev cpputest libsqlite3-dev libtool uuid-dev git \
  autoconf bison flex libcmocka-dev libnetfilter-queue-dev \
  libunwind-dev libmnl-dev ethtool wget libpcre3 libpcre3-dev \
  libgperftools-dev curl tar
log "All dependencies installed."

# ─────────────────────────────────────────────
#  STEP 3: Install LibDAQ
# ─────────────────────────────────────────────
section "STEP 3: Building LibDAQ"
cd "$BUILD_DIR"
if [[ ! -d "libdaq" ]]; then
  git clone https://github.com/snort3/libdaq.git
fi
cd libdaq
./bootstrap
./configure
make -j"$(nproc)"
make install
ldconfig
log "LibDAQ installed successfully."

# ─────────────────────────────────────────────
#  STEP 4: Install Gperftools
# ─────────────────────────────────────────────
section "STEP 4: Building Gperftools"
cd "$BUILD_DIR"
if [[ ! -d "gperftools" ]]; then
  git clone https://github.com/gperftools/gperftools.git
fi
cd gperftools
./autogen.sh
./configure
make -j"$(nproc)"
make install
ldconfig
log "Gperftools installed successfully."

# ─────────────────────────────────────────────
#  STEP 5: Clone & Build Snort 3
# ─────────────────────────────────────────────
section "STEP 5: Building Snort 3"
cd "$BUILD_DIR"
if [[ ! -d "snort3" ]]; then
  git clone https://github.com/snort3/snort3.git
fi
cd snort3
./configure_cmake.sh --prefix="$SNORT_PREFIX" --enable-tcmalloc
cd build
make -j"$(nproc)"
make install
ldconfig
log "Snort 3 built and installed."

# ─────────────────────────────────────────────
#  STEP 6: Verify Installation
# ─────────────────────────────────────────────
section "STEP 6: Verifying Snort Installation"
if ! command -v snort &>/dev/null; then
  # Try adding /usr/local/bin to PATH explicitly
  export PATH="$SNORT_PREFIX/bin:$PATH"
fi

SNORT_VERSION=$(snort -V 2>&1 | grep -i "version" | head -n1 || true)
if [[ -z "$SNORT_VERSION" ]]; then
  error "Snort installation could not be verified. Check the build logs."
fi
log "Snort installed: $SNORT_VERSION"

# ─────────────────────────────────────────────
#  STEP 7: Create Directory Structure
# ─────────────────────────────────────────────
section "STEP 7: Creating Directory Structure"
mkdir -p "$SNORT_RULES_DIR"
mkdir -p "$SNORT_CONF_DIR/builtin_rules"
mkdir -p "$SNORT_CONF_DIR/lists"
mkdir -p "$SNORT_CONF_DIR/appid"
mkdir -p "$SNORT_LOG_DIR"
mkdir -p "$SNORT_PREFIX/lib/snort_dynamicrules"
log "Directory structure created."

# ─────────────────────────────────────────────
#  STEP 8: Download Community Rules
# ─────────────────────────────────────────────
section "STEP 8: Downloading Snort Community Rules"
cd "$BUILD_DIR"
RULES_URL="https://www.snort.org/downloads/community/snort3-community-rules.tar.gz"
wget -q --show-progress -O snort3-community-rules.tar.gz "$RULES_URL" || {
  warn "Could not download community rules. Skipping (you can add rules manually later)."
}

if [[ -f "snort3-community-rules.tar.gz" ]]; then
  tar -xzf snort3-community-rules.tar.gz
  cp snort3-community-rules/snort3-community.rules "$SNORT_RULES_DIR/"
  log "Community rules installed at $SNORT_RULES_DIR/snort3-community.rules"
fi

# ─────────────────────────────────────────────
#  STEP 9: Configure snort.lua
# ─────────────────────────────────────────────
section "STEP 9: Writing snort.lua Configuration"

# Backup existing config if present
if [[ -f "$SNORT_CONF_DIR/snort.lua" ]]; then
  cp "$SNORT_CONF_DIR/snort.lua" "$SNORT_CONF_DIR/snort.lua.bak"
  warn "Existing snort.lua backed up to snort.lua.bak"
fi

# Copy default snort.lua from the build source
if [[ -f "$BUILD_DIR/snort3/lua/snort.lua" ]]; then
  cp "$BUILD_DIR/snort3/lua/snort.lua" "$SNORT_CONF_DIR/snort.lua"
else
  # Write a minimal working snort.lua if source not found
  cat > "$SNORT_CONF_DIR/snort.lua" <<'LUACONF'
-- Minimal Snort 3 Configuration

HOME_NET = 'PLACEHOLDER_HOME_NET'
EXTERNAL_NET = '!$HOME_NET'

include 'snort_defaults.lua'

ips =
{
  enable_builtin_rules = true,
  include = 'PLACEHOLDER_RULES_PATH',
  variables = default_variables
}

alert_fast =
{
  file = true,
  packet = false,
}
LUACONF
fi

# Inject HOME_NET and rules path
sed -i "s|PLACEHOLDER_HOME_NET|${HOME_NET}|g" "$SNORT_CONF_DIR/snort.lua"
sed -i "s|PLACEHOLDER_RULES_PATH|${SNORT_RULES_DIR}/snort3-community.rules|g" "$SNORT_CONF_DIR/snort.lua"

log "snort.lua configured."

# Copy default includes if available
if [[ -f "$BUILD_DIR/snort3/lua/snort_defaults.lua" ]]; then
  cp "$BUILD_DIR/snort3/lua/snort_defaults.lua" "$SNORT_CONF_DIR/"
  log "snort_defaults.lua copied."
fi

# ─────────────────────────────────────────────
#  STEP 10: Disable NIC Offloading
# ─────────────────────────────────────────────
section "STEP 10: Configuring Network Interface ($IFACE)"
ethtool -K "$IFACE" gro off lro off 2>/dev/null || warn "Could not disable GRO/LRO on $IFACE (may not be supported)."
log "GRO and LRO disabled on $IFACE."

# Persist via systemd service
cat > /etc/systemd/system/snort3-ethtool.service <<EOF
[Unit]
Description=Disable GRO and LRO for Snort on ${IFACE}
After=network.target

[Service]
Type=oneshot
ExecStart=/sbin/ethtool -K ${IFACE} gro off lro off
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable snort3-ethtool.service &>/dev/null
log "Ethtool persistence service enabled."

# ─────────────────────────────────────────────
#  STEP 11: Validate Snort Config
# ─────────────────────────────────────────────
section "STEP 11: Validating Snort Configuration"
snort -c "$SNORT_CONF_DIR/snort.lua" \
      --daq-dir "$SNORT_PREFIX/lib/daq" \
      --plugin-path "$SNORT_PREFIX/lib/snort_dynamicrules" \
      -q && log "Snort configuration validated successfully." \
          || warn "Validation had warnings — check $SNORT_CONF_DIR/snort.lua manually."

# ─────────────────────────────────────────────
#  STEP 12: Create Systemd Service for Snort 3
# ─────────────────────────────────────────────
section "STEP 12: Installing Snort 3 Systemd Service"

SNORT_BIN=$(command -v snort || echo "$SNORT_PREFIX/bin/snort")

cat > /etc/systemd/system/snort3.service <<EOF
[Unit]
Description=Snort 3 Network Intrusion Detection System
Documentation=https://snort.org
After=network.target snort3-ethtool.service
Wants=snort3-ethtool.service

[Service]
Type=simple
User=root
ExecStart=${SNORT_BIN} \\
  -c ${SNORT_CONF_DIR}/snort.lua \\
  -i ${IFACE} \\
  -A alert_fast \\
  -s 65535 \\
  -k none \\
  -l ${SNORT_LOG_DIR} \\
  --daq-dir ${SNORT_PREFIX}/lib/daq \\
  --plugin-path ${SNORT_PREFIX}/lib/snort_dynamicrules
Restart=on-failure
RestartSec=5
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable snort3.service
systemctl start snort3.service
sleep 2

if systemctl is-active --quiet snort3; then
  log "Snort 3 service is running."
else
  warn "Snort 3 service did not start cleanly. Check: journalctl -u snort3 -n 50"
fi

# ─────────────────────────────────────────────
#  STEP 13: Create a Helper Alias
# ─────────────────────────────────────────────
section "STEP 13: Adding Helper Commands"

cat >> /etc/bash.bashrc <<'ALIASES'

# ── Snort 3 Helpers ──────────────────────────
alias snort-status='systemctl status snort3'
alias snort-start='systemctl start snort3'
alias snort-stop='systemctl stop snort3'
alias snort-restart='systemctl restart snort3'
alias snort-logs='tail -f /var/log/snort/alert_fast.txt'
alias snort-validate='snort -c /usr/local/etc/snort/snort.lua --daq-dir /usr/local/lib/daq -q'
ALIASES

log "Bash aliases added (reload shell or run: source /etc/bash.bashrc)"

# ─────────────────────────────────────────────
#  Done!
# ─────────────────────────────────────────────
echo ""
echo -e "${GREEN}${BOLD}"
echo "  ╔══════════════════════════════════════════════════════╗"
echo "  ║          ✔  Snort 3 Installation Complete!           ║"
echo "  ╚══════════════════════════════════════════════════════╝"
echo -e "${NC}"
echo -e "${BOLD}Summary:${NC}"
echo -e "  Snort Binary    : $(command -v snort)"
echo -e "  Config File     : $SNORT_CONF_DIR/snort.lua"
echo -e "  Rules Dir       : $SNORT_RULES_DIR"
echo -e "  Log Dir         : $SNORT_LOG_DIR"
echo -e "  Interface       : $IFACE"
echo -e "  Home Network    : $HOME_NET"
echo ""
echo -e "${BOLD}Useful Commands:${NC}"
echo -e "  View alerts     : tail -f $SNORT_LOG_DIR/alert_fast.txt"
echo -e "  Service status  : systemctl status snort3"
echo -e "  View logs       : journalctl -u snort3 -f"
echo -e "  Validate config : snort -c $SNORT_CONF_DIR/snort.lua --daq-dir $SNORT_PREFIX/lib/daq"
echo ""
warn "Remember: Update HOME_NET in $SNORT_CONF_DIR/snort.lua if '$HOME_NET' is not your subnet."
warn "For registered/subscriber rules, visit https://www.snort.org and replace the community rules."
echo ""
