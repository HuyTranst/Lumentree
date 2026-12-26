# Hướng dẫn cài đặt Lumentree Hub trên OpenWrt

## 1. Yêu cầu phần cứng OpenWrt
- Router/Modem chạy OpenWrt 21.02 trở lên.
- Dung lượng trống khuyến nghị: tối thiểu **20 MB** (nếu flash trong nhỏ, nên dùng USB Extroot hoặc lưu database vào `/mnt/sda1` qua biến môi trường `LUMENTREE_DATA_DIR`).
- RAM trống khuyến nghị: tối thiểu **32 MB** (HUB tiêu thụ khoảng 18–25 MB RAM).

## 2. Cài đặt nhanh qua SSH

```sh
ssh root@192.168.1.1
opkg update
opkg install git git-http python3 python3-light python3-sqlite3 python3-pip python3-logging
git clone https://github.com/HuyTranst/Lumentree.git /tmp/lumentree-src
sh /tmp/lumentree-src/hub/install/install.sh
```

## 3. Kiểm tra dịch vụ

```sh
/etc/init.d/lumentree-hub status
logread -f | grep lumentree
```

Sau khi cài đặt thành công, mở trình duyệt trên điện thoại hoặc máy tính cùng mạng LAN và truy cập:
`http://192.168.1.1:8080` (thay bằng IP LAN của router OpenWrt).

## 4. Thay đổi cổng hoặc thư mục lưu dữ liệu
Chỉnh sửa `/etc/init.d/lumentree-hub` và thêm biến môi trường `LUMENTREE_PORT` hoặc `LUMENTREE_DATA_DIR`, sau đó chạy:

```sh
/etc/init.d/lumentree-hub restart
```
