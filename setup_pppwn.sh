#!/bin/sh
# PPPwn setup script for Keenetic Extra (KN-1710/1713, mipsel)
# Run on the router via SSH: sh /tmp/setup_pppwn.sh
# PS4 FW: 11.00 | GoldHEN payload

set -e

PPPWN_URL="https://github.com/xfangfang/PPPwn_cpp/releases/download/1.0.0/mipsel-linux-musl.zip"

PAYLOAD_DIR="/opt/share/pppwn"
BIN_DIR="/opt/bin"

echo "=== PPPwn Setup for Keenetic (mipsel) ==="
echo ""

# --- Check Entware ---
if [ ! -f "$BIN_DIR/opkg" ]; then
    echo "[!] Entware not found at $BIN_DIR/opkg"
    echo "[!] See README.md — install Entware first"
    exit 1
fi
echo "[+] Entware found"

# --- Install deps ---
if ! command -v unzip >/dev/null 2>&1; then
    opkg install unzip
fi

# --- Create payload directory ---
mkdir -p "$PAYLOAD_DIR"
echo "[+] Payload dir: $PAYLOAD_DIR"

# --- Download pppwn binary ---
echo "[*] Downloading pppwn_cpp (mipsel-linux-musl)..."
cd /tmp
rm -f pppwn.zip pppwn pppwn.tar.gz
/opt/bin/wget -q -O pppwn.zip "$PPPWN_URL" || {
    echo "[!] Download failed"
    exit 1
}
unzip -o pppwn.zip
# archive may contain a tar.gz
if [ ! -f pppwn ] && [ -f *.tar.gz ]; then
    tar xzf *.tar.gz
fi
[ -f pppwn ] || { echo "[!] pppwn binary not found after unzip"; exit 1; }
cp pppwn "$BIN_DIR/pppwn"
chmod +x "$BIN_DIR/pppwn"
echo "[+] pppwn installed: $(ls -lh $BIN_DIR/pppwn | awk '{print $5}')"

# --- Stage files ---
# Copy stage1.bin and stage2.bin from payloads/ via scp before running this script:
#   scp payloads/stage1_1100.bin root@192.168.1.1:/opt/share/pppwn/stage1.bin
#   scp payloads/stage2_1100.bin root@192.168.1.1:/opt/share/pppwn/stage2.bin
if [ ! -f "$PAYLOAD_DIR/stage1.bin" ] || [ ! -f "$PAYLOAD_DIR/stage2.bin" ]; then
    echo "[!] stage1.bin or stage2.bin not found in $PAYLOAD_DIR"
    echo "[!] Copy them first from payloads/ directory (see README)"
    exit 1
fi
echo "[+] stage1.bin: $(wc -c < $PAYLOAD_DIR/stage1.bin) bytes"
echo "[+] stage2.bin: $(wc -c < $PAYLOAD_DIR/stage2.bin) bytes"

# --- Write init script ---
echo ""
echo "[*] Writing /opt/etc/init.d/S99pppwn..."

cp /dev/stdin /opt/etc/init.d/S99pppwn << 'EOF'
#!/bin/sh

ENABLED=yes
INTERFACE=br0
FW=1100
STAGE1=/opt/share/pppwn/stage1.bin
STAGE2=/opt/share/pppwn/stage2.bin
PIDFILE=/var/run/pppwn.pid
# PS4 MAC address — set to block PS4 internet access (leave empty to skip)
PS4_MAC=

_watchdog() {
    local pid=$1 log=$2 stuck=0
    while kill -0 "$pid" 2>/dev/null; do
        sleep 10
        if tail -1 "$log" 2>/dev/null | grep -qE "Waiting for LCP configure reject|Waiting for stage1 to resume|Defeating KASLR"; then
            stuck=$((stuck + 1))
            if [ $stuck -ge 9 ]; then
                echo "[$(date)] Watchdog: pppwn stuck, restarting..." >> "$log"
                kill "$pid" 2>/dev/null
                return
            fi
        else
            stuck=0
        fi
    done
}

_loop() {
    if [ -n "$PS4_MAC" ]; then
        iptables -I FORWARD -m mac --mac-source "$PS4_MAC" -j DROP 2>/dev/null || true
    fi
    while true; do
        echo "[$(date)] Starting PPPwn..." >> /var/log/pppwn.log
        /opt/bin/pppwn \
            --interface "$INTERFACE" \
            --fw "$FW" \
            --stage1 "$STAGE1" \
            --stage2 "$STAGE2" \
            --auto-retry >> /var/log/pppwn.log 2>&1 &
        PPPWN_PID=$!
        _watchdog $PPPWN_PID /var/log/pppwn.log &
        WATCHDOG_PID=$!
        wait $PPPWN_PID
        kill $WATCHDOG_PID 2>/dev/null
        wait $WATCHDOG_PID 2>/dev/null
        echo "[$(date)] PPPwn exited, restarting in 5s..." >> /var/log/pppwn.log
        sleep 5
    done
}

start() {
    echo "Starting PPPwn on $INTERFACE (FW $FW)..."
    _loop &
    echo $! > "$PIDFILE"
    echo "PPPwn started (PID $(cat $PIDFILE))"
}

stop() {
    echo "Stopping PPPwn..."
    if [ -f "$PIDFILE" ]; then
        kill "$(cat $PIDFILE)" 2>/dev/null
        rm -f "$PIDFILE"
    fi
    killall pppwn 2>/dev/null || true
}

status() {
    if [ -f "$PIDFILE" ] && kill -0 "$(cat $PIDFILE)" 2>/dev/null; then
        echo "PPPwn is running (PID $(cat $PIDFILE))"
    else
        echo "PPPwn is not running"
    fi
}

case "$1" in
    start)   start ;;
    stop)    stop ;;
    restart) stop; sleep 1; start ;;
    status)  status ;;
    *)       echo "Usage: $0 {start|stop|restart|status}" ;;
esac
EOF

chmod +x /opt/etc/init.d/S99pppwn
echo "[+] Init script written"

# --- Summary ---
echo ""
echo "=== Setup complete ==="
echo ""
echo "Files installed:"
ls -lh "$PAYLOAD_DIR/"
ls -lh "$BIN_DIR/pppwn"
echo ""
echo "Test manually (Ctrl+C to stop):"
echo "  /opt/bin/pppwn --interface br0 --fw 1100 \\"
echo "      --stage1 $PAYLOAD_DIR/stage1.bin \\"
echo "      --stage2 $PAYLOAD_DIR/stage2.bin"
echo ""
echo "Daemon control:"
echo "  /opt/etc/init.d/S99pppwn start|stop|restart|status"
echo "  tail -f /var/log/pppwn.log"
