#!/bin/sh
# Bộ cài đặt tự động Lumentree Solar Energy Hub cho OpenWrt
set -e

INSTALL_DIR="/opt/lumentree-hub"
SERVICE_NAME="lumentree-hub"

echo "=== Cài đặt Lumentree Solar Energy Hub trên OpenWrt ==="

if ! command -v opkg >/dev/null 2>&1; then
    echo "Cảnh báo: Không tìm thấy opkg. Đảm bảo thiết bị đang chạy OpenWrt/Linux."
else
    echo "[1/5] Cập nhật danh sách gói opkg và cài Python3 + SQLite..."
    opkg update
    opkg install python3 python3-light python3-sqlite3 python3-pip python3-logging || true
fi

echo "[2/5] Cài đặt thư viện Python nhẹ (requests, paho-mqtt)..."
pip3 install --no-cache-dir requests paho-mqtt

echo "[3/5] Sao chép mã nguồn vào $INSTALL_DIR..."
mkdir -p "$INSTALL_DIR"
SCRIPT_DIR="$(cd "$(dirname "$0")/../.." && pwd)"
cp -r "$SCRIPT_DIR/hub" "$INSTALL_DIR/"
cp -r "$SCRIPT_DIR/web" "$INSTALL_DIR/"
mkdir -p "$INSTALL_DIR/hub/logs" "$INSTALL_DIR/hub/database"

echo "[4/5] Cài đặt dịch vụ khởi động cùng OpenWrt (/etc/init.d/$SERVICE_NAME)..."
cp "$INSTALL_DIR/hub/install/lumentree-hub.init" "/etc/init.d/$SERVICE_NAME"
chmod +x "/etc/init.d/$SERVICE_NAME"
/etc/init.d/$SERVICE_NAME enable

echo "[5/5] Khởi động Lumentree Solar Energy Hub..."
/etc/init.d/$SERVICE_NAME restart

LAN_IP=$(uci get network.lan.ipaddr 2>/dev/null || echo "192.168.1.1")
echo "=== Hoàn tất! Truy cập Web Local tại: http://$LAN_IP:8080 ==="
