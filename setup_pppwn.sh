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

# Install accel-ppp for PPPoE internet server (needed after exploit)
if ! command -v accel-pppd >/dev/null 2>&1; then
    opkg install accel-ppp || { echo "[!] Failed to install accel-ppp"; exit 1; }
fi

# Write accel-ppp config
cat > /opt/etc/accel-ppp.conf << 'ACCELEOF'
[core]
log-error=/var/log/accel-ppp.log
thread-count=1

[pppoe]
interface=br0
ac-name=PS4-Net

[sessions]
max-starting=4
max-started=4

[ip-pool]
192.168.99.2-192.168.99.10,name=ps4pool

[ppp]
ipcp=1
ipv6cp=0
mtu=1480
mru=1480
unit=100

[dns]
dns1=8.8.8.8
dns2=8.8.4.4

[log]
log-file=/var/log/accel-ppp.log

[modules]
log_file
pppoe
auth_noauth
ippool
ACCELEOF

cat > /opt/etc/init.d/S99pppwn << 'EOF'
#!/bin/sh

INTERFACE=br0
FW=1100
STAGE1=/opt/share/pppwn/stage1.bin
STAGE2=/opt/share/pppwn/stage2.bin
WAN=eth2.2
PS4_SUBNET=192.168.99.0/24
PIDFILE=/var/run/pppwn-loop.pid
LOG=/var/log/pppwn.log

setup_nat() {
    echo 1 > /proc/sys/net/ipv4/ip_forward
    iptables -t nat -C POSTROUTING -s "$PS4_SUBNET" -o "$WAN" -j MASQUERADE 2>/dev/null || \
        iptables -t nat -A POSTROUTING -s "$PS4_SUBNET" -o "$WAN" -j MASQUERADE
}

wait_ppp_up() {
    for i in $(seq 1 30); do
        ip link show ppp100 >/dev/null 2>&1 && return 0
        sleep 1
    done
    return 1
}

wait_ppp_down() {
    while ip link show ppp100 >/dev/null 2>&1; do
        sleep 5
    done
}

loop() {
    while true; do
        echo "[$(date)] Starting PPPwn exploit..." >> "$LOG"
        /opt/bin/pppwn \
            --interface "$INTERFACE" \
            --fw "$FW" \
            --stage1 "$STAGE1" \
            --stage2 "$STAGE2" \
            --auto-retry >> "$LOG" 2>&1
        echo "[$(date)] PPPwn done, starting PPPoE internet server..." >> "$LOG"
        setup_nat
        /opt/sbin/accel-pppd -c /opt/etc/accel-ppp.conf -p /var/run/accel-ppp.pid -d
        if wait_ppp_up; then
            echo "[$(date)] PPPoE session up, waiting for PS4 to disconnect..." >> "$LOG"
            wait_ppp_down
        fi
        echo "[$(date)] PS4 disconnected, killing accel-ppp..." >> "$LOG"
        kill "$(cat /var/run/accel-ppp.pid 2>/dev/null)" 2>/dev/null
        killall accel-pppd 2>/dev/null || true
        rm -f /var/run/accel-ppp.pid
        echo "[$(date)] Restarting exploit mode in 3s..." >> "$LOG"
        sleep 3
    done
}

start() {
    echo "Starting PPPwn service..."
    loop &
    echo $! > "$PIDFILE"
    echo "PPPwn service started (PID $(cat $PIDFILE))"
}

stop() {
    echo "Stopping PPPwn service..."
    if [ -f "$PIDFILE" ]; then
        kill "$(cat $PIDFILE)" 2>/dev/null
        rm -f "$PIDFILE"
    fi
    killall pppwn 2>/dev/null || true
    kill "$(cat /var/run/accel-ppp.pid 2>/dev/null)" 2>/dev/null || true
    killall accel-pppd 2>/dev/null || true
    rm -f /var/run/accel-ppp.pid
}

status() {
    if [ -f "$PIDFILE" ] && kill -0 "$(cat $PIDFILE)" 2>/dev/null; then
        echo "PPPwn service is running (PID $(cat $PIDFILE))"
        if ip link show ppp100 >/dev/null 2>&1; then
            echo "PPPoE internet session: UP"
        else
            echo "PPPoE internet session: waiting for PS4"
        fi
    else
        echo "PPPwn service is not running"
    fi
}

case "$1" in
    start)   start ;;
    stop)    stop ;;
    restart) stop; sleep 2; start ;;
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
