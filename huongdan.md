# Hướng Dẫn Sử Dụng & Vận Hành Lumentree Solar Energy Pro

Hệ thống giám sát điện năng lượng mặt trời **Lumentree** gồm 3 thành phần đồng bộ:
1. **OpenWrt Local Hub** (`hub/` bản Python + SQLite và `hub-go/` bản Go siêu nhẹ cho router flash nhỏ).
2. **Web Local Solar Energy Pro** (`web/`): Truy cập trực tiếp qua trình duyệt trong mạng LAN (`http://192.168.1.188:8080`).
3. **Ứng dụng Mobile độc lập** (`ios/` SwiftUI & `android/` Kotlin Jetpack Compose): Kết nối trực tiếp Lumentree Cloud HTTP API + MQTT Modbus-RTU, dùng được ở bất kỳ đâu (4G/Wi-Fi).

---

## 1. Cấu trúc thư mục dự án (`D:\Lumentree-Hub`)

- `hub/`: Mã nguồn OpenWrt Hub (Python 3 + SQLite 9 bảng + script cài đặt `hub/install/`).
- `hub-go/`: Mã nguồn OpenWrt Hub bằng Go thuần (`CGO_ENABLED=0`), biên dịch tĩnh cho `mipsel_24kc` và nén UPX còn `~1.63 MB`.
- `web/`: Giao diện Web Local (`index.html`, `css/style.css`, `js/app.js`).
- `ios/`: Ứng dụng iOS SwiftUI (`project.yml`, `LumentreeSolar/`).
- `android/`: Ứng dụng Android Kotlin + Jetpack Compose (`app/`).
- `.github/workflows/`: Tự động biên dịch song song `build-ipa.yml` (iOS TrollStore IPA) và `build-apk.yml` (Android APK).
- `backups/`: Bản sao lưu cấu hình `mova-hub` và OpenWrt `192.168.1.188`.

---

## 2. Cài đặt & Vận hành OpenWrt Hub (`192.168.1.188`)

### Router OpenWrt dung lượng Flash lớn (>= 20 MB trống)
```sh
opkg update
opkg install git git-http python3 python3-light python3-sqlite3 python3-pip python3-logging
git clone https://github.com/HuyTranst/Lumentree.git /tmp/lumentree-src
sh /tmp/lumentree-src/hub/install/install.sh
```

### Router OpenWrt Flash nhỏ 16 MB (như `192.168.1.188` còn 6.7 MB trống)
Dùng bản **Go binary tĩnh (`hub-go`)** để không cài thêm gói `opkg` và không ảnh hưởng `mova-hub` (`:8088`, `:19974`, `:19980`):
- File thực thi: `/usr/bin/lumentree-hub`
- Dịch vụ `procd`: `/etc/init.d/lumentree-hub` (`START=96`, cổng `8080`)
- Dữ liệu lưu trữ: `/etc/lumentree-hub/store.json`

Lệnh quản lý trên OpenWrt qua SSH:
```sh
/etc/init.d/lumentree-hub status
/etc/init.d/lumentree-hub restart
logread -f | grep lumentree
```
Truy cập Web Local tại: **`http://192.168.1.188:8080`**

---

## 3. Cài đặt & Sử dụng App iOS / Android

### Tải file cài đặt từ GitHub Actions
Mỗi lần cập nhật mã nguồn lên `main`, GitHub Actions tự động biên dịch đồng thời 2 nền tảng:
- **iOS (`LumentreeSolar-TrollStore-IPA`)**: Cài đặt qua **TrollStore** (chỉ hỗ trợ các phiên bản iOS/iPadOS tương thích CoreTrust của TrollStore).
- **Android (`LumentreeSolar-Android-APK`)**: Tải file `.apk` và cài trực tiếp lên điện thoại Android.

### Cấu hình lần đầu & Đổi Device ID
- Ứng dụng **không đặt sẵn Device ID mặc định**. Khi cài đặt lần đầu, app sẽ yêu cầu nhập **Device ID** của biến tần Lumentree (ví dụ `H250521206`) và nhấn **Lưu & Kết nối**.
- Để đổi thiết bị khác: vào tab **Cài Đặt** -> nhập **Device ID** mới -> nhấn **Lưu ID & Kết nối lại** (hoặc **Save ID & Kết nối** trên Android).
- Khi mở bàn phím nhập liệu, nhấn nút **Ẩn bàn phím** (iOS trên thanh công cụ bàn phím; Android ở góc phải màn hình Cài Đặt hoặc vuốt ẩn).

---

## 4. Cấu hình Biểu giá EVN & Cảnh báo Cloud ntfy

### Biểu giá điện EVN
- Mặc định cấu hình 6 bậc thang sinh hoạt EVN + VAT `8%` (có thể chỉnh sửa đơn giá từng bậc, giới hạn kWh, VAT % và đơn giá tùy chỉnh trong tab **Tính Toán** / **Cài Đặt**).
- Tiền tiết kiệm được tính từ phần điện NLMT tự tiêu thụ giúp giảm lượng điện mua EVN ở các bậc cao; điện phát ngược lên lưới được tách riêng.

### Cảnh báo sự cố qua Cloud ntfy (`https://ntfy.sh`)
1. Cài app **ntfy** trên điện thoại (iOS/Android), nhấn **`+`** để Subscribe một **Topic** riêng (ví dụ `lumentree-nha-ban-123`).
2. Trong mục **CẢNH BÁO HỆ THỐNG (Cloud ntfy)** của HUB/App:
   - **Server URL**: `https://ntfy.sh`
   - **Topic**: nhập đúng tên Topic đã Subscribe trên điện thoại.
   - **Access Token**: để trống nếu dùng `ntfy.sh` miễn phí.
   - Bật công tắc cảnh báo -> **Lưu cài đặt** -> nhấn **Gửi tin nhắn thử nghiệm** để kiểm tra.
3. **Cảnh báo mất sản lượng PV**: HUB kiểm tra mỗi `3 phút` trong khung giờ `07:00 – 17:00`. Nếu công suất PV `<= ngưỡng` liên tục **10 lần** (~30 phút) và kết nối MQTT vẫn bình thường thì mới gửi cảnh báo; khi PV phát lại sẽ tự reset bộ đếm và báo phục hồi.

---

## 5. Tổng hợp các lỗi đã gặp & Cách đã khắc phục

| Vấn đề gặp phải | Nguyên nhân gốc | Cách đã khắc phục |
|---|---|---|
| **Dữ liệu 3 tháng giống hệt nhau** | API `/lesvr/getMonthData` của Lumentree luôn trả về dữ liệu tháng hiện tại bất kể truyền tháng cũ. | Chuyển hoàn toàn sang lấy từng ngày qua `/lesvr/getAllDayData` (chạy song song nhiều luồng) trên cả Python Hub, Go Hub, iOS và Android. |
| **Flash OpenWrt `192.168.1.188` không đủ cài Python** | `/overlay` chỉ còn `6.7 MB` trống, cài `python3` + `sqlite3` sẽ đầy flash và có nguy cơ ảnh hưởng `mova-hub`. | Xây dựng bản Go tĩnh `hub-go` (`GOOS=linux GOARCH=mipsle GOMIPS=softfloat`), nén UPX còn `1.63 MB`, chạy độc lập ở cổng `8080`. |
| **App iOS không lấy được dữ liệu 3 tháng** | 1) Đặt đồng thời `NSAllowsLocalNetworking` và `NSAllowsArbitraryLoads` làm iOS ATS chặn HTTP `lesvr.suntcn.com`.<br>2) Server Lumentree đóng kết nối nếu thiếu `User-Agent` di động.<br>3) `serverTime` 13 chữ số cần ép `Int64`. | Bỏ `NSAllowsLocalNetworking`, cấu hình `NSExceptionDomains` cho `suntcn.com`; thêm `User-Agent` di động và ép `int64Value` cho `serverTime`; bỏ `try?` nuốt lỗi và hiển thị tiến trình `X/88 ngày`. |
| **App iOS che mất đường dây chuyển động** | 4 thẻ node ở góc có khung viền & nền mờ rộng che mất phần giữa sơ đồ. | Bỏ toàn bộ khung 4 node, chỉ giữ icon vector + số liệu gọn ở 4 góc để đường cong phát sáng và hạt năng lượng chạy rõ nét. |
| **Mở lại app sau 5 phút chạy nền bị treo "Đang kết nối"** | Socket TCP MQTT cũ bị hệ điều hành cắt ngầm ở trạng thái *half-open*; khi quay lại app tiếp tục gửi vào socket chết. | Lắng nghe `scenePhase` (iOS) và `ON_RESUME`/`ON_STOP` (Android) để đóng socket khi xuống nền, kết nối lại tức thì khi mở app + thêm watchdog timeout `15 giây`. |
| **GitHub Actions lỗi runner `macos-14` / `macos-13` & Gradle cache** | Runner `macos-14-arm64-us-default` không khả dụng, `macos-13` bị kẹt hàng đợi, dịch vụ cache Gradle trên GitHub có lúc lỗi HTTP 400. | Tách riêng 2 workflow `build-ipa.yml` (`macos-15`) và `build-apk.yml` (`ubuntu-latest`, `cache-disabled: true`) để biên dịch song song ổn định. |
