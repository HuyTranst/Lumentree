# Hướng dẫn cấu hình hệ thống

## 1. Thiết bị mặc định
- **Device ID**: `H250521206` (có thể đổi trong tab **Cài Đặt** trên Web hoặc iOS).
- **Múi giờ**: `Asia/Ho_Chi_Minh` (UTC+7).

## 2. Biểu giá điện sinh hoạt bậc thang EVN
Mặc định cấu hình 6 bậc thang sinh hoạt EVN (cập nhật đơn giá và VAT % trực tiếp trong **Cài Đặt -> Cấu hình biểu giá điện EVN**).

## 3. Cấu hình cảnh báo Cloud ntfy
1. Cài ứng dụng **ntfy** trên iOS (App Store) hoặc Android.
2. Tạo một Topic riêng khó đoán (ví dụ: `lumentree-solar-h250521206-abc`) và đăng ký (Subscribe) topic đó trên điện thoại.
3. Trên Web/iOS của HUB, vào **Cài Đặt -> CẢNH BÁO HỆ THỐNG (Cloud ntfy)**:
   - Server URL: `https://ntfy.sh`
   - Topic: nhập tên topic vừa tạo
   - Bật công tắc **Bật gửi thông báo Cloud ntfy**
   - Nhấn **Lưu cấu hình cảnh báo**, sau đó nhấn **Gửi tin nhắn thử nghiệm** để kiểm tra.
