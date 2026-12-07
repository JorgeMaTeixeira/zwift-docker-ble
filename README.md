# zwift-docker-ble

Direct PC **Bluetooth Low Energy (BLE)** support via Linux **BlueZ** for [`netbrain/zwift`](https://github.com/netbrain/zwift) (Docker / Podman) — **no Zwift Companion phone bridge required**.

Supports smart trainers (ERG, gradients, power, cadence), heart rate monitors, and **Zwift Virtual Shifting** (**Zwift Ride**, **Zwift Click**, **Zwift Play**).

> [!NOTE]
> **AI Assistance Disclaimer:** This project's TCP loopback patch, proxy, launcher, and installer scripts were developed and debugged with AI assistance (Antigravity / Gemini) and validated in real-world riding sessions on Linux (Zorin OS 18.1 / Ubuntu 24.04) with a Tacx Neo 2T, Zwift Ride, Zwift Click, and Google Pixel Watch 2.

---

## Why this exists

By default, [`netbrain/zwift`](https://github.com/netbrain/zwift) runs Zwift under `wine-devel` inside a container, where Windows 10 UWP Bluetooth (`BleWin10Lib.dll`) fails to load. Users are forced to bridge all BLE devices through the Zwift Companion app on a smartphone over Wi-Fi.

When multiple BLE devices (trainer, Zwift Ride, Zwift Click, smartwatch) share a phone's 2.4 GHz radio alongside Bluetooth audio (e.g., earbuds) and Wi-Fi bridging, BLE packet congestion can cause **1–2+ second delays** on virtual shifting and power/resistance updates.

[`bpauli/zwift-bootstrap`](https://github.com/bpauli/zwift-bootstrap) solved native Linux BlueZ BLE for Zwift using a replacement `BleWin10Lib.dll` shim + `zwift-bootstrap-ble` helper over an `AF_UNIX` socket. However, `netbrain/zwift` ships **`wine-devel`** (not `wine-staging`), which does not translate `Z:\...` paths in `AF_UNIX` `connect()` calls to host Linux Unix sockets.

**`zwift-docker-ble` bridges that gap** with a minimal, reversible add-on for `netbrain/zwift`:
1. Patches `shim/blewin10lib.c` to support `127.0.0.1:<port>` (`AF_INET` with `TCP_NODELAY`) when `ZWIFT_BLE_SOCKET=127.0.0.1:<port>`.
2. Runs a tiny Python loopback proxy (`ble-tcp-proxy.py`) between `127.0.0.1:21599` and `zwift-bootstrap-ble`'s Unix socket.
3. Injects the compiled `blewin10lib.dll` into the `netbrain/zwift` container at runtime via `CONTAINER_EXTRA_ARGS` in `~/.config/zwift/config` (read-only bind mounts).

```text
ZwiftApp.exe (Wine inside Docker/Podman)
   │
   ▼  (calls Windows BLE APIs)
BleWin10Lib.dll (patched shim, mounted :ro)
   │
   ▼  (TCP 127.0.0.1:21599, TCP_NODELAY, --network host)
ble-tcp-proxy.py (host)
   │
   ▼  (AF_UNIX socket)
zwift-bootstrap-ble (host)
   │
   ▼  (D-Bus / BlueZ)
PC Bluetooth Adapter ──▶ Trainer, Zwift Ride, Zwift Click, HRM
```

---

## Does this survive `netbrain/zwift` updates?

**Yes.** Updating the `zwift` script or pulling a new `docker.io/netbrain/zwift:latest` image does not overwrite `~/.config/zwift/config`, `~/.local/bin/zwift-ble`, or `~/.local/share/zwift-ble/blewin10lib.dll`. Because the DLL is bind-mounted at container startup, every new container image automatically uses it.

*(Only if a future Zwift game update changes the internal C++ ABI of `BleWin10Lib.dll` would you need to update `zwift-bootstrap-ble` / `blewin10lib.c`.)*

---

## Prerequisites

- Working [`netbrain/zwift`](https://github.com/netbrain/zwift) installation (`zwift` command in `PATH`)
- `docker` or `podman`
- Linux host with **BlueZ** (`bluetoothctl show` shows `Powered: yes`)
- `python3`, `curl`, `tar`, `sha256sum`
- *Optional:* `x86_64-w64-mingw32-gcc` (if not installed on the host, `install.sh` automatically compiles `blewin10lib.dll` inside a temporary `debian:bookworm-slim` container)

---

## Installation

1. Clone this repository and run the installer:
   ```bash
   git clone https://github.com/JorgeMaTeixeira/zwift-docker-ble.git
   cd zwift-docker-ble
   chmod +x install.sh uninstall.sh bin/zwift-ble bin/ble-tcp-proxy.py
   ./install.sh
   ```
2. During installation, you will be asked if you want to run:
   ```bash
   sudo setcap cap_net_admin+ep ~/.local/bin/zwift-bootstrap-ble
   ```
   This is optional, but recommended so `zwift-bootstrap-ble` can request fast BLE connection intervals (30–50 ms) from the Linux kernel (~4s pairing instead of ~25–60s).
3. Ensure `~/.local/bin` is in your `PATH`.

### What `install.sh` modifies
- Downloads and SHA-256 verifies `zwift-bootstrap-ble` (`v0.7.1`) into `~/.local/bin/zwift-bootstrap-ble`.
- Compiles `shim/blewin10lib.c` into `~/.local/share/zwift-ble/blewin10lib.dll`.
- Installs `ble-tcp-proxy.py` into `~/.local/share/zwift-ble/` and `zwift-ble` into `~/.local/bin/`.
- Backs up `~/.config/zwift/config` and appends a `# BEGIN zwift-docker-ble` ... `# END zwift-docker-ble` block setting `NETWORKING="host"` and `CONTAINER_EXTRA_ARGS+=(...)`.

---

## Usage

Launch Zwift using **`zwift-ble`** instead of `zwift`:

```bash
zwift-ble
```

All arguments are forwarded to `zwift` (for example, `ZWIFT_RIDER="alice" zwift-ble`). When you close Zwift, `zwift-ble` automatically stops the proxy and `zwift-bootstrap-ble`.

### Selecting a specific Bluetooth adapter (multiple adapters / USB dongle)
If your PC has multiple Bluetooth adapters (e.g., built-in `hci0` plus a dedicated USB dongle `hci1`), set `ZWIFT_BLE_ADAPTER` to the adapter name (`hci1`) or its Bluetooth MAC address from `bluetoothctl list` (recommended for USB dongles, as `hciN` numbers can change across reboots):

```bash
bluetoothctl list
ZWIFT_BLE_ADAPTER=00:1A:7D:DA:71:13 zwift-ble
```

You can also persist `ZWIFT_BLE_ADAPTER="00:1A:7D:DA:71:13"` in `~/.config/zwift/config`. When unset, `zwift-bootstrap-ble` defaults to `hci0`.

### First-time pairing in Zwift
1. Open the **Paired Devices** screen in Zwift.
2. Click the **gear icon** (top-right) and select **Use Built-in Bluetooth** (instead of *Zwift Companion*).
3. Pair your trainer, controllers (Zwift Ride / Click), and heart rate monitor.

> [!TIP]
> You do **not** need to pair your trainer or sensors in your Linux desktop Bluetooth settings first — `zwift-bootstrap-ble` discovers and connects to them directly when Zwift scans.

---

## Custom wrappers (e.g., Home Assistant scripts)

If you already use a custom wrapper script that calls `zwift` and waits on the container, you can start `zwift-bootstrap-ble` and `ble-tcp-proxy.py` in your wrapper instead of using `zwift-ble`:

```bash
BLE_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/zwift-ble"
BLE_SOCKET="${BLE_DIR}/zwift-ble.sock"
mkdir -p "${BLE_DIR}" && rm -f "${BLE_SOCKET}"

zwift-bootstrap-ble "${BLE_SOCKET}" --parent $$ &
for _ in $(seq 1 30); do [[ -S ${BLE_SOCKET} ]] && break; sleep 0.1; done
python3 "${HOME}/.local/share/zwift-ble/ble-tcp-proxy.py" 21599 "${BLE_SOCKET}" &
```

---

## Troubleshooting

- **Warning: `connection interval for ...: Cannot allocate memory (os error 12)`**
  Non-fatal warning when the kernel rejects a fast connection-interval request for a specific device. As long as `connected <device>` follows, the device connects normally using its own interval.
- **Smartwatch HR drops (e.g., Pixel Watch / Wear OS):**
  Watches using BLE Resolvable Private Addresses or Wear OS HR broadcast can drop if no active workout is open on the watch or if competing with the phone's Wear OS link. A dedicated BLE chest/arm strap is much more reliable.
- **PC Bluetooth range / interference:**
  If your PC tower is under a desk or far from the trainer, a cheap USB Bluetooth 5.3 dongle on a short USB 2.0 extension cable placed near the trainer eliminates interference.

---

## Uninstall

```bash
./uninstall.sh
```

This removes the managed block from `~/.config/zwift/config` (keeping a timestamped backup) and deletes `~/.local/bin/zwift-ble`, `~/.local/bin/zwift-bootstrap-ble`, and `~/.local/share/zwift-ble/`.

---

## Credits & License

- **`zwift-bootstrap-ble` and original `shim/blewin10lib.c`:** [bpauli/zwift-bootstrap](https://github.com/bpauli/zwift-bootstrap), dual-licensed under **Apache-2.0 OR MIT** (see [LICENSE-APACHE](LICENSE-APACHE) and [LICENSE-MIT](LICENSE-MIT)).
- **Containerized Zwift on Linux:** [netbrain/zwift](https://github.com/netbrain/zwift).
