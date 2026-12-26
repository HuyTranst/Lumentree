# Lumentree Solar Energy Hub + iOS App (Solar Energy Pro)

Hệ thống giám sát điện năng lượng mặt trời Lumentree hoàn chỉnh, chạy độc lập trực tiếp trên **modem/router OpenWrt**, tích hợp giao diện **Web Local** và **ứng dụng iOS SwiftUI** đồng bộ dữ liệu từ cùng một HUB.

## Tính năng chính

1. **OpenWrt Solar Energy Hub (`hub/`)**:
   - Tự động khởi động cùng modem (`procd` service), giới hạn tài nguyên RAM/CPU, không ảnh hưởng chức năng router.
   - Kết nối trực tiếp **Lumentree Cloud HTTP API** và **MQTT Modbus-RTU (`lesvr.suntcn.com:1886`)** với cơ chế tự động kết nối lại khi mất mạng.
   - Cơ sở dữ liệu **SQLite (WAL mode)** gồm 9 bảng (`devices`, `realtime_data`, `energy_daily`, `energy_monthly`, `energy_history`, `evn_tariff`, `settings`, `alerts`, `sync_logs`).
   - Đồng bộ dữ liệu lịch sử **3 tháng gần nhất** khi khởi động và tự động hàng ngày lúc `00:15` (giờ Việt Nam `Asia/Ho_Chi_Minh`) bằng `UPSERT`.
2. **Tính tiền điện bậc thang EVN & Tiết kiệm**:
   - Hỗ trợ cấu hình động số bậc, giới hạn kWh, đơn giá từng bậc, thuế VAT % và đơn giá tùy chỉnh.
   - Phân biệt rõ điện NLMT tự tiêu thụ và điện phát ngược lên lưới.
3. **Cảnh báo sự cố qua Cloud ntfy**:
   - Kiểm tra công suất PV mỗi 3 phút trong khung giờ `07:00 – 17:00`. Nếu PV <= ngưỡng cấu hình liên tục **10 lần** (khoảng 30 phút), tự động gửi cảnh báo qua `ntfy.sh` và hiển thị cảnh báo đỏ trên Web + iOS.
   - Reset bộ đếm khi PV hoạt động lại và gửi thông báo phục hồi. Phân biệt mất kết nối với lỗi PV = 0.
4. **Giao diện Solar Energy Pro (Web Local + iOS SwiftUI)**:
   - Sơ đồ dòng điện chuyển động theo thời gian thực (Vàng: PV, Xanh lá: Tải nhà, Cam: EVN, Xanh dương: Pin).
   - Floating Dock 4 nút: **Trang Chủ**, **Dữ Liệu**, **Tính Toán**, **Cài Đặt**.

## Tài liệu hướng dẫn

- [Hướng dẫn cài đặt trên OpenWrt](INSTALL_OPENWRT.md)
- [Hướng dẫn cài đặt ứng dụng iOS qua TrollStore](INSTALL_IOS.md)
- [Hướng dẫn cấu hình hệ thống & EVN & ntfy](CONFIGURATION.md)
