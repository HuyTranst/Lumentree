# Hướng dẫn cài đặt ứng dụng iOS (TrollStore)

## 1. Lưu ý tương thích TrollStore
- **TrollStore** chỉ hỗ trợ cài đặt trên các phiên bản iOS/iPadOS tương thích với lỗ hổng CoreTrust (ví dụ iOS 14.0 – 16.6.1, 16.7 RC, 17.0 trên các thiết bị được TrollStore hỗ trợ).
- Không phải mọi phiên bản iOS mới đều cài được TrollStore. Nếu thiết bị không hỗ trợ TrollStore, bạn có thể dùng Web Local (`http://<IP-HUB>:8080`) và chọn **Thêm vào Màn hình chính (Add to Home Screen)** trong Safari.

## 2. Tải file IPA từ GitHub
1. Truy cập GitHub repository: `https://github.com/HuyTranst/Lumentree`
2. Vào mục **Actions** -> chọn workflow **Build iOS IPA (TrollStore)** mới nhất -> tải Artifact `LumentreeSolar-TrollStore-IPA` (hoặc tải trực tiếp từ mục **Releases**).
3. Giải nén để lấy file `LumentreeSolar-TrollStore.ipa`.

## 3. Cài đặt bằng TrollStore
1. Mở file `LumentreeSolar-TrollStore.ipa` trên iPhone/iPad và chọn **Chia sẻ -> TrollStore**.
2. Nhấn **Install** để cài đặt ứng dụng **Solar Energy Pro**.
3. Mở ứng dụng, vào tab **Cài Đặt**, nhập **IP HUB** (ví dụ `192.168.1.1`) và **Port** (`8080`) để kết nối với OpenWrt Hub trong mạng LAN.

## 4. Khi ra ngoài mạng LAN
- Mặc định HUB không mở cổng ra Internet để đảm bảo an toàn.
- Khi ra ngoài mạng LAN, ứng dụng sẽ hiển thị thông báo không kết nối được HUB và giữ lại dữ liệu cập nhật gần nhất kèm thời gian ghi nhận.
- Để xem từ xa an toàn, khuyến nghị cài **WireGuard VPN** hoặc **Tailscale** trực tiếp trên router OpenWrt.
