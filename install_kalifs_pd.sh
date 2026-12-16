#!/data/data/com.termux/files/usr/bin/bash
#
# install-kali.sh
# Install Kali (proot-distro) CLI environment.
# Bypasses systemd postinst failures inside proot containers.
#
# Env overrides:
#   DISTRO=name          distro to install (default: kalifs)
#   KALI_USER=name       user to create (default: kali)
#   KALI_PASS=pass       password for that user (default: kali)
#   FRESH=1              wipe + recreate the distro before installing
#

show_banner() {
  red=$(tput setaf 1 2>/dev/null); green=$(tput setaf 2 2>/dev/null)
  yellow=$(tput setaf 3 2>/dev/null); blue=$(tput setaf 4 2>/dev/null)
  white=$(tput setaf 7 2>/dev/null); reset=$(tput sgr0 2>/dev/null)
  printf "${blue}\n
#    #    #    #       ###    #       ### #     # #     # #     #
#   #    # #   #        #     #        #  ##    # #     #  #   #
#  #    #   #  #        #     #        #  # #   # #     #   # #
###    #     # #        #     #        #  #  #  # #     #    #
#  #   ####### #        #     #        #  #   # #     #   # #
#   #  #     # #        #     #        #  #    ## #     #  #   #
#    # #     # ####### ###    ####### ### #     #  #####  #     #
                                                Termux CLI

${yellow}Kali Linux CLI installer for Termux (proot-distro)${reset}
${green}Author: ${white}NMX [nurxrun]${reset}\n\n"
}

show_banner

set -euo pipefail

DISTRO="${DISTRO:-kalifs}"
KUSER="${KALI_USER:-kali}"
KPASS="${KALI_PASS:-kali}"
CLI_PKGS="${CLI_PKGS:-kali-tools-top10}"

die() { echo "ERROR: $*" >&2; exit 1; }

login_c() { proot-distro login "$DISTRO" -- bash -c "$1"; }

install_host_deps() {
    echo "== host: updating + full-upgrading Termux =="
    pkg update -y
    pkg upgrade -y
    pkg install -y proot-distro
}

patch_binaries() {
    echo "== container: applying proot/systemd workarounds =="
    login_c '
        shim() {
            local bin="$1"
            [ -f "$bin" ] || return 0
            [ "$(head -c6 "$bin" 2>/dev/null)" = "#!/bin/" ] && return 0
            mv "$bin" "$bin.real"
            printf "#!/bin/sh\nexit 0\n" > "$bin"
            chmod 755 "$bin"
            echo "    shimmed $bin"
        }
        for b in systemctl systemd-tmpfiles systemd-sysusers systemd-machine-id-setup udevadm; do
            for p in /usr/bin/$b /usr/sbin/$b /bin/$b /sbin/$b; do
                [ -e "$p" ] && [ ! -L "$p" ] && shim "$p"
            done
        done
        [ -s /etc/machine-id ] || printf "00000000000000000000000000000000\n" > /etc/machine-id
        if [ ! -x /usr/sbin/policy-rc.d ]; then
            printf "#!/bin/sh\nexit 101\n" > /usr/sbin/policy-rc.d
            chmod 755 /usr/sbin/policy-rc.d
        fi
    '
}

sysusers_bootstrap() {
    echo "== container: making sure system/daemon users exist =="
    login_c '
        sysusers_create() {
            local f u g
            for f in /usr/lib/sysusers.d/*.conf; do
                [ -f "$f" ] || continue
                while read -r u g; do
                    [ -z "$u" ] && continue
                    case "$u" in
                        \#*|!*|"") continue ;;
                        g*) set -- $g; [ -n "$1" ] && grep -q "^$1:" /etc/group || groupadd --system "$1" 2>/dev/null ;;
                        u*) set -- $g; [ -n "$1" ] && grep -q "^$1:" /etc/passwd || useradd --system --shell /usr/sbin/nologin "$1" 2>/dev/null ;;
                    esac
                done < "$f"
            done
        }
        sysusers_create
        for u in messagebus polkitd pulse rtkit cups avahi _apt; do
            grep -q "^$u:" /etc/passwd || useradd --system --shell /usr/sbin/nologin "$u" 2>/dev/null || true
        done
        grep -q "^messagebus:" /etc/passwd && echo "    daemon users: OK" || echo "    WARNING: messagebus missing"
    '
}

recover() {
    login_c 'export DEBIAN_FRONTEND=noninteractive; dpkg --configure -a' >/dev/null 2>&1 || true
    login_c 'export DEBIAN_FRONTEND=noninteractive; apt-get install -f -y -o Dpkg::Options::="--force-confold" >/dev/null 2>&1' || true
}

verify_clean() {
    login_c 'dpkg --audit >/dev/null 2>&1; apt-get check >/dev/null 2>&1'
}

fresh_install() {
    echo "== host: recreating distro ${DISTRO} =="
    proot-distro list 2>&1 | grep -qE "^  \* ${DISTRO}([[:space:]]|$)" && proot-distro remove "$DISTRO"
    proot-distro install kalilinux/kali-rolling --name "$DISTRO"
}

bootstrap() {
    echo "== container: apt update + sudo/dbus =="
    login_c 'export DEBIAN_FRONTEND=noninteractive; apt-get update >/dev/null 2>&1'
    for i in 1 2 3; do
        if login_c 'export DEBIAN_FRONTEND=noninteractive; apt-get install -y --no-install-recommends sudo dbus >/dev/null 2>&1' && verify_clean; then
            return 0
        fi
        patch_binaries
        sysusers_bootstrap
        recover
    done
    die "could not install sudo/dbus"
}

add_user() {
    echo "== container: creating user ${KUSER}:${KPASS} =="
    login_c "
        id ${KUSER} >/dev/null 2>&1 || useradd -m -s /bin/bash ${KUSER}
        echo '${KUSER}:${KPASS}' | chpasswd
        printf '${KUSER}  ALL=(ALL:ALL) ALL\n' > /etc/sudoers.d/${KUSER}
        chmod 440 /etc/sudoers.d/${KUSER}
    "
}

install_tools() {
    echo "== container: installing CLI packages (${CLI_PKGS}) =="
    for i in 1 2 3 4 5; do
        if login_c "export DEBIAN_FRONTEND=noninteractive; export APT_LISTCHANGES_FRONTEND=none; apt-get install -y -o Dpkg::Options::=\"--force-confold\" -o Dpkg::Options::=\"--force-confdef\" ${CLI_PKGS}" && verify_clean; then
            echo "    CLI packages installed successfully."
            return 0
        fi
        echo "    apt aborted at systemd postinst; patching and reconfiguring..."
        patch_binaries
        sysusers_bootstrap
        recover
    done
    login_c 'dpkg --audit'
    die "CLI package install still has broken packages (see audit above)"
}

make_launcher() {
    echo "== host: creating launcher ${PREFIX}/bin/kalifs =="
    local L="${PREFIX}/bin/kalifs"
    cat > "$L" <<EOF
#!/data/data/com.termux/files/usr/bin/bash
proot-distro login ${DISTRO} --user ${KUSER}
EOF
    chmod 755 "$L"
    echo "    launcher ready -> run:  kalifs"
}

finish() {
    echo "== final verification =="
    login_c "
        dpkg --audit
        apt-get check
        sudo -V | head -1
        sudo -u ${KUSER} true && echo \"    sudo: OK for user ${KUSER}\"
    "
}

install_host_deps
command -v proot-distro >/dev/null 2>&1 || die "run me inside Termux (proot-distro missing)"
fresh_install
patch_binaries
sysusers_bootstrap
bootstrap
add_user
install_tools
make_launcher
finish

echo ""
echo "Done."
echo "  1) Run: kalifs    (logs into Kali CLI as ${KUSER})"
echo "  2) Login user: ${KUSER}   pass: ${KPASS}   (sudo available)"

