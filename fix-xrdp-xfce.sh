#!/usr/bin/env bash
#
# fix-xrdp-xfce.sh
#
# Fixes the xrdp + XFCE black screen on Ubuntu VMs that have two graphics
# adapters (VMware SVGA + NVIDIA vGPU). See README.md for the full writeup.
#
# What it does:
#   1. Forces xorgxrdp into software rendering (DRI/DRI3 off, Glamor off)
#      while leaving glamoregl loaded so module symbols still resolve.
#   2. Isolates xrdp's Xorg from system-wide configs (e.g. 20-nvidia.conf)
#      by pointing -configdir at an empty drop-in directory.
#
# Safe to re-run. Timestamped backups are written next to each edited file.

set -euo pipefail

XORG_CONF="/etc/X11/xrdp/xorg.conf"
SESMAN_INI="/etc/xrdp/sesman.ini"
DROPIN_DIR="/etc/X11/xrdp/xorg.conf.d"
STAMP="$(date +%Y%m%d-%H%M%S)"

red()   { printf '\033[31m%s\033[0m\n' "$*"; }
green() { printf '\033[32m%s\033[0m\n' "$*"; }
yellow(){ printf '\033[33m%s\033[0m\n' "$*"; }

if [[ "${EUID}" -ne 0 ]]; then
    red "Please run as root (sudo $0)."
    exit 1
fi

for f in "${XORG_CONF}" "${SESMAN_INI}"; do
    if [[ ! -f "${f}" ]]; then
        red "Expected file not found: ${f}"
        red "Is xrdp + xorgxrdp installed? (apt install xrdp xorgxrdp)"
        exit 1
    fi
done

backup() {
    local f="$1"
    cp -a "${f}" "${f}.bak-${STAMP}"
    yellow "  backup: ${f}.bak-${STAMP}"
}

# ---------------------------------------------------------------------------
# 1. xorg.conf: confirm glamoregl is loaded, then force software rendering
# ---------------------------------------------------------------------------
green "[1/3] Patching ${XORG_CONF}"
backup "${XORG_CONF}"

if ! grep -q 'glamoregl' "${XORG_CONF}"; then
    yellow "  WARNING: 'Load \"glamoregl\"' not found in ${XORG_CONF}."
    yellow "  On a stock install it lives in the Module section. Without it you"
    yellow "  may hit 'undefined symbol: glamor_xv_init'. Check the file manually."
else
    green "  glamoregl already loaded (good)"
fi

if grep -q 'Option[[:space:]]*"DRI3"[[:space:]]*"0"' "${XORG_CONF}"; then
    green "  software-rendering options already present, skipping"
else
    # Insert the three options immediately after the xorgxrdp Driver line,
    # inside the Device section.
    if ! grep -q 'Driver[[:space:]]*"xorgxrdp"' "${XORG_CONF}"; then
        red "  Could not find the 'Driver \"xorgxrdp\"' line in the Device section."
        red "  Add these three Options to that Device section by hand:"
        red '      Option "DRI"    "0"'
        red '      Option "DRI3"   "0"'
        red '      Option "Glamor" "off"'
    else
        awk '
            /Driver[ \t]+"xorgxrdp"/ && !done {
                print
                print "    Option \"DRI\"    \"0\""
                print "    Option \"DRI3\"   \"0\""
                print "    Option \"Glamor\" \"off\""
                done = 1
                next
            }
            { print }
        ' "${XORG_CONF}" > "${XORG_CONF}.tmp"
        mv "${XORG_CONF}.tmp" "${XORG_CONF}"
        green "  added DRI/DRI3/Glamor-off options to the xorgxrdp Device section"
    fi
fi

# ---------------------------------------------------------------------------
# 2. Empty drop-in directory so xrdp ignores system-wide Xorg configs
# ---------------------------------------------------------------------------
green "[2/3] Creating isolated config dir ${DROPIN_DIR}"
mkdir -p "${DROPIN_DIR}"
touch "${DROPIN_DIR}/dummy.conf"
green "  ${DROPIN_DIR}/dummy.conf in place"

# ---------------------------------------------------------------------------
# 3. sesman.ini: point Xorg at the empty config dir
# ---------------------------------------------------------------------------
green "[3/3] Patching ${SESMAN_INI}"
backup "${SESMAN_INI}"

if grep -q 'param=xrdp/xorg.conf.d' "${SESMAN_INI}"; then
    green "  -configdir already set, skipping"
elif ! grep -q '^param=Xorg' "${SESMAN_INI}"; then
    red "  Could not find 'param=Xorg' under the [Xorg] section."
    red "  Add these two lines to the [Xorg] param list by hand, after param=Xorg:"
    red "      param=-configdir"
    red "      param=xrdp/xorg.conf.d"
else
    awk '
        /^param=Xorg[[:space:]]*$/ && !done {
            print
            print "param=-configdir"
            print "param=xrdp/xorg.conf.d"
            done = 1
            next
        }
        { print }
    ' "${SESMAN_INI}" > "${SESMAN_INI}.tmp"
    mv "${SESMAN_INI}.tmp" "${SESMAN_INI}"
    green "  added -configdir xrdp/xorg.conf.d to the [Xorg] param list"
fi

# ---------------------------------------------------------------------------
# Show what changed
# ---------------------------------------------------------------------------
echo
yellow "Diffs (review before reconnecting):"
echo "----- ${XORG_CONF} -----"
diff -u "${XORG_CONF}.bak-${STAMP}" "${XORG_CONF}" || true
echo "----- ${SESMAN_INI} -----"
diff -u "${SESMAN_INI}.bak-${STAMP}" "${SESMAN_INI}" || true

echo
green "Done. Restarting xrdp..."
systemctl restart xrdp
green "Reconnect from your RDP client. XFCE should paint immediately."
echo
yellow "If anything looks wrong, restore with:"
yellow "  cp -a ${XORG_CONF}.bak-${STAMP} ${XORG_CONF}"
yellow "  cp -a ${SESMAN_INI}.bak-${STAMP} ${SESMAN_INI}"
yellow "  systemctl restart xrdp"
