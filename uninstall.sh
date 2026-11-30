#!/usr/bin/env bash
set -euo pipefail

# Uninstaller for zwift-docker-ble.

SHARE_DIR="${HOME}/.local/share/zwift-ble"
BIN_DIR="${HOME}/.local/bin"
CONFIG_FILE="${HOME}/.config/zwift/config"

echo "=== zwift-docker-ble uninstaller ==="

if [[ -f "${CONFIG_FILE}" ]]; then
    cp "${CONFIG_FILE}" "${CONFIG_FILE}.bak.$(date +%Y%m%d%H%M%S)"
    python3 -c '
import pathlib, re
p = pathlib.Path("'"${CONFIG_FILE}"'")
text = p.read_text()
text = re.sub(r"\n?# BEGIN zwift-docker-ble.*?# END zwift-docker-ble\n?", "\n", text, flags=re.S)
p.write_text(text.rstrip() + "\n")
'
    echo "[*] Removed zwift-docker-ble block from ${CONFIG_FILE}"
fi

rm -f "${BIN_DIR}/zwift-ble" "${BIN_DIR}/zwift-bootstrap-ble"
rm -rf "${SHARE_DIR}"

echo "[*] Removed installed binaries and DLL files."
echo "=== Uninstall complete. Your netbrain/zwift setup is back to default. ==="
