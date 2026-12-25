
#!/bin/bash

set -Eeuo pipefail

# ==========================================
# BeEF-XSS Installation
# Kali NetHunter Rootless
# ==========================================

if [ "$EUID" -ne 0 ]; then
    echo "[ERROR] Run as NetHunter root:"
    echo "nethunter -r"
    exit 1
fi

BLUE='\033[1;34m'
GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

info() {
    printf "${BLUE}[*] %s${NC}\n" "$1"
}

success() {
    printf "${GREEN}[OK] %s${NC}\n" "$1"
}

error() {
    printf "${RED}[ERROR] %s${NC}\n" "$1"
}

trap 'error "Installation failed at line $LINENO."' ERR

# 1. Update Kali
info "Updating Kali packages..."
apt update
apt upgrade -y

# 2. Install BeEF-XSS
info "Installing BeEF-XSS..."
apt install -y beef-xss

# 3. Verify installation
if ! dpkg-query -W -f='${Status}' beef-xss 2>/dev/null | grep -q "install ok installed"; then
    error "BeEF-XSS installation failed."
    exit 1
fi

# 4. Verify installation directory
if [ ! -f /usr/share/beef-xss/beef ]; then
    error "BeEF executable not found."
    exit 1
fi

# 5. Check launcher
if command -v beef-xss >/dev/null 2>&1; then
    success "BeEF-XSS command is available."
else
    info "BeEF launcher command not found; executable is installed."
fi

success "BeEF-XSS installation completed."

echo
info "Installation directory: /usr/share/beef-xss"
info "Configuration: /etc/beef-xss/config.yaml"

