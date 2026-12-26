#!/bin/sh
set -e
SERVICE_NAME="lumentree-hub"
INSTALL_DIR="/opt/lumentree-hub"

echo "Đang dừng và gỡ bỏ $SERVICE_NAME..."
if [ -f "/etc/init.d/$SERVICE_NAME" ]; then
    /etc/init.d/$SERVICE_NAME stop || true
    /etc/init.d/$SERVICE_NAME disable || true
    rm -f "/etc/init.d/$SERVICE_NAME"
fi
rm -rf "$INSTALL_DIR"
echo "Đã gỡ bỏ Lumentree Solar Energy Hub."
