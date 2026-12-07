#!/usr/bin/env bash
set -euo pipefail

# Installer for zwift-docker-ble (direct PC BlueZ Bluetooth LE for netbrain/zwift).

ZWIFT_BOOTSTRAP_VERSION="v0.7.1"
TARBALL="zwift-bootstrap_0.7.1_linux_amd64.tar.gz"
BASE_URL="https://github.com/bpauli/zwift-bootstrap/releases/download/${ZWIFT_BOOTSTRAP_VERSION}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHARE_DIR="${HOME}/.local/share/zwift-ble"
BIN_DIR="${HOME}/.local/bin"
CONFIG_DIR="${HOME}/.config/zwift"
CONFIG_FILE="${CONFIG_DIR}/config"
BLE_PORT="21599"

echo "=== zwift-docker-ble installer ==="

# 1. Check prerequisites
for cmd in curl tar sha256sum python3; do
    if ! command -v "${cmd}" >/dev/null 2>&1; then
        echo "Error: required command '${cmd}' not found." >&2
        exit 1
    fi
done

CONTAINER_TOOL=""
if command -v podman >/dev/null 2>&1; then
    CONTAINER_TOOL="podman"
elif command -v docker >/dev/null 2>&1; then
    CONTAINER_TOOL="docker"
else
    echo "Error: neither docker nor podman found in PATH." >&2
    exit 1
fi

if command -v bluetoothctl >/dev/null 2>&1; then
    powered_any=0
    adapter_count=0
    while read -r _ addr _; do
        [[ -z "${addr}" ]] && continue
        adapter_count=$((adapter_count + 1))
        if bluetoothctl show "${addr}" 2>/dev/null | grep -q "Powered: yes"; then
            powered_any=1
        fi
    done < <(bluetoothctl list 2>/dev/null || true)

    if [[ "${adapter_count}" -eq 0 ]]; then
        echo "Warning: no Bluetooth adapters found ('bluetoothctl list')."
    elif [[ "${powered_any}" -eq 0 ]]; then
        echo "Warning: no powered Bluetooth adapter found ('bluetoothctl list')."
        echo "Make sure Bluetooth is enabled on the adapter you want to use before running Zwift."
    elif [[ "${adapter_count}" -gt 1 ]]; then
        echo "[*] Multiple Bluetooth adapters detected. Set ZWIFT_BLE_ADAPTER=<MAC|hciN> to choose one (see README)."
    fi
fi

mkdir -p "${SHARE_DIR}" "${BIN_DIR}" "${CONFIG_DIR}"

# 2. Download and verify zwift-bootstrap-ble
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "${TMP_DIR}"' EXIT

echo "[*] Downloading zwift-bootstrap ${ZWIFT_BOOTSTRAP_VERSION}..."
curl -fsSL "${BASE_URL}/${TARBALL}" -o "${TMP_DIR}/${TARBALL}"
curl -fsSL "${BASE_URL}/checksums.txt" -o "${TMP_DIR}/checksums.txt"

echo "[*] Verifying SHA-256 checksum..."
(cd "${TMP_DIR}" && grep "${TARBALL}" checksums.txt | sha256sum -c -)

echo "[*] Extracting zwift-bootstrap-ble..."
tar -xzf "${TMP_DIR}/${TARBALL}" -C "${TMP_DIR}"
install -m 755 "${TMP_DIR}/zwift-bootstrap-ble" "${BIN_DIR}/zwift-bootstrap-ble"
cp "${TMP_DIR}/LICENSE-APACHE" "${TMP_DIR}/LICENSE-MIT" "${SHARE_DIR}/"

# 3. Compile patched blewin10lib.dll
cp "${SCRIPT_DIR}/shim/blewin10lib.c" "${SHARE_DIR}/blewin10lib.c"

if command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
    echo "[*] Compiling blewin10lib.dll using host MinGW-w64..."
    x86_64-w64-mingw32-gcc -O2 -Wall -Wextra -D_WIN32_WINNT=0x0601 \
        -static-libgcc -s -shared -Wl,--kill-at -Wl,--no-insert-timestamp \
        -o "${SHARE_DIR}/blewin10lib.dll" "${SHARE_DIR}/blewin10lib.c" -lws2_32
else
    echo "[*] Host x86_64-w64-mingw32-gcc not found; compiling blewin10lib.dll in a temporary ${CONTAINER_TOOL} container..."
    "${CONTAINER_TOOL}" run --rm -v "${SHARE_DIR}:/work" -w /work debian:bookworm-slim bash -c "
        apt-get update -qq && \
        apt-get install -qq -y --no-install-recommends gcc-mingw-w64-x86-64 >/dev/null && \
        x86_64-w64-mingw32-gcc -O2 -Wall -Wextra -D_WIN32_WINNT=0x0601 \
            -static-libgcc -s -shared -Wl,--kill-at -Wl,--no-insert-timestamp \
            -o blewin10lib.dll blewin10lib.c -lws2_32 && \
        chown $(id -u):$(id -g) blewin10lib.dll
    "
fi

# 4. Install proxy and generic launcher
install -m 755 "${SCRIPT_DIR}/bin/ble-tcp-proxy.py" "${SHARE_DIR}/ble-tcp-proxy.py"
install -m 755 "${SCRIPT_DIR}/bin/zwift-ble" "${BIN_DIR}/zwift-ble"

# 5. Optional CAP_NET_ADMIN for fast BLE connection intervals (30-50 ms)
echo
echo "[?] Optional: grant CAP_NET_ADMIN to ${BIN_DIR}/zwift-bootstrap-ble?"
echo "    This allows faster initial sensor pairing (~4s instead of ~25-60s)."
read -r -p "    Run 'sudo setcap cap_net_admin+ep ${BIN_DIR}/zwift-bootstrap-ble'? [y/N] " REPLY
if [[ "${REPLY}" =~ ^[Yy]$ ]]; then
    sudo setcap cap_net_admin+ep "${BIN_DIR}/zwift-bootstrap-ble" || echo "Warning: setcap failed, continuing without it."
fi

# 6. Update ~/.config/zwift/config idempotently
touch "${CONFIG_FILE}"
BACKUP_FILE="${CONFIG_FILE}.bak.$(date +%Y%m%d%H%M%S)"
cp "${CONFIG_FILE}" "${BACKUP_FILE}"
echo "[*] Backed up ${CONFIG_FILE} to ${BACKUP_FILE}"

# Remove previous managed block if present
python3 -c '
import pathlib, re
p = pathlib.Path("'"${CONFIG_FILE}"'")
text = p.read_text()
text = re.sub(r"\n?# BEGIN zwift-docker-ble.*?# END zwift-docker-ble\n?", "\n", text, flags=re.S)
p.write_text(text.rstrip() + "\n")
'

cat >> "${CONFIG_FILE}" <<EOF

# BEGIN zwift-docker-ble
NETWORKING="host"
CONTAINER_EXTRA_ARGS+=(
    -e "ZWIFT_BLE_SOCKET=127.0.0.1:${BLE_PORT}"
    -v "${SHARE_DIR}/blewin10lib.dll:/home/user/.wine/drive_c/Program Files (x86)/Zwift/BleWin10Lib.dll:ro"
    -v "${SHARE_DIR}/blewin10lib.dll:/home/user/.wine/drive_c/Program Files (x86)/Zwift/BleWin10Lib_fallback.dll:ro"
)
# END zwift-docker-ble
EOF

echo
echo "=== Installation complete! ==="
echo "1. Make sure ${BIN_DIR} is in your PATH."
echo "2. Launch Zwift with: zwift-ble"
echo "3. In Zwift's Paired Devices screen, click the gear icon and select 'Use Built-in Bluetooth'."
