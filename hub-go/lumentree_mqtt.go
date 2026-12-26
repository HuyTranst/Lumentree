package main

import (
	"bytes"
	"encoding/binary"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"strings"
	"sync"
	"time"
)

func unmask(enc []byte) string {
	b := make([]byte, len(enc))
	for i, x := range enc {
		b[i] = x ^ 0x5A
	}
	return string(b)
}

var (
	mqttBroker   = "lesvr.suntcn.com:1886"
	mqttUsername = unmask([]byte{0x3B, 0x2A, 0x2A, 0x2F, 0x29, 0x3F, 0x28})
	mqttPassword = unmask([]byte{0x3B, 0x2A, 0x2A, 0x6C, 0x6C, 0x6C})
)

func crc16Modbus(data []byte) uint16 {
	crc := uint16(0xFFFF)
	for _, b := range data {
		crc ^= uint16(b)
		for i := 0; i < 8; i++ {
			if crc&1 != 0 {
				crc = (crc >> 1) ^ 0xA001
			} else {
				crc >>= 1
			}
		}
	}
	return crc
}

func buildModbusReadFrame() []byte {
	adu := []byte{1, 3, 0, 0, 0, 151}
	crc := crc16Modbus(adu)
	return append(adu, byte(crc&0xFF), byte(crc>>8))
}

func readReg(db []byte, regIdx int, signed bool, factor float64) *float64 {
	off := regIdx * 2
	if off+2 > len(db) {
		return nil
	}
	var val float64
	if signed {
		val = float64(int16(binary.BigEndian.Uint16(db[off:off+2]))) * factor
	} else {
		val = float64(binary.BigEndian.Uint16(db[off:off+2])) * factor
	}
	val = float64(int(val*100+0.5)) / 100.0
	return &val
}

func parseModbusHex(payloadHex string) map[string]any {
	sep := "2b2b2b2b"
	respHex := ""
	if idx := strings.Index(payloadHex, sep); idx >= 0 {
		rest := payloadHex[idx+len(sep):]
		if strings.HasPrefix(rest, "0103") {
			respHex = rest
		}
	} else if strings.HasPrefix(payloadHex, "0103") {
		respHex = payloadHex
	}
	if len(respHex) < 12 {
		return nil
	}
	frame, err := hex.DecodeString(respHex)
	if err != nil || len(frame) < 6 {
		return nil
	}
	expCrc := binary.LittleEndian.Uint16(frame[len(frame)-2:])
	if crc16Modbus(frame[:len(frame)-2]) != expCrc {
		return nil
	}
	db := frame[3 : len(frame)-2]
	if len(db) != 190 && len(db) != 198 && len(db) != 202 && len(db) != 302 {
		return nil
	}

	pv1 := readReg(db, 22, false, 1.0)
	pv2 := readReg(db, 74, false, 1.0)
	var pvTotal *float64
	if pv1 != nil || pv2 != nil {
		v := 0.0
		if pv1 != nil {
			v += *pv1
		}
		if pv2 != nil {
			v += *pv2
		}
		pvTotal = &v
	}

	batPRaw := readReg(db, 61, true, 1.0)
	var batP *float64
	batSt := "Nghỉ"
	if batPRaw != nil {
		v := -(*batPRaw)
		batP = &v
		if v > 0 {
			batSt = "Đang sạc"
		} else if v < 0 {
			batSt = "Đang xả"
		}
	}

	gridW := readReg(db, 59, true, 1.0)
	gridSt := "Không tải"
	if gridW != nil {
		if *gridW > 0 {
			gridSt = "Đang mua EVN"
		} else if *gridW < 0 {
			gridSt = "Đang phát lưới"
		}
	}

	var tempC *float64
	if tr := readReg(db, 24, true, 1.0); tr != nil {
		t := float64(int(((*tr-1000.0)/10.0)*10)) / 10.0
		if t > -40 && t < 150 {
			tempC = &t
		}
	}

	var batCurr *float64
	if bc := readReg(db, 12, true, 0.01); bc != nil {
		v := -(*bc)
		batCurr = &v
	}

	now := nowVN()
	return map[string]any{
		"pv_power_w":        pvTotal,
		"pv1_power_w":       pv1,
		"pv1_voltage_v":     readReg(db, 20, false, 1.0),
		"pv2_power_w":       pv2,
		"pv2_voltage_v":     readReg(db, 72, false, 1.0),
		"battery_soc_pct":   readReg(db, 50, false, 1.0),
		"battery_power_w":   batP,
		"battery_status":    batSt,
		"battery_voltage_v": readReg(db, 11, false, 0.01),
		"battery_current_a": batCurr,
		"grid_power_w":      gridW,
		"grid_status":       gridSt,
		"grid_voltage_v":    readReg(db, 15, false, 0.1),
		"load_power_w":      readReg(db, 67, true, 1.0),
		"ac_out_power_w":    readReg(db, 18, false, 1.0),
		"ac_out_voltage_v":  readReg(db, 13, false, 0.1),
		"ac_out_freq_hz":    readReg(db, 16, false, 0.01),
		"device_temp_c":     tempC,
		"inverter_status":   "Đang hoạt động",
		"error_code":        nil,
		"updated_at":        now.Format("15:04:05"),
		"timestamp":         now.Format(time.RFC3339),
	}
}

type MqttPoller struct {
	mu         sync.RWMutex
	deviceSN   string
	interval   time.Duration
	connected  bool
	lastErr    string
	lastMsgAt  time.Time
	reconnects int
	latest     map[string]any
	stopCh     chan struct{}
}

func NewMqttPoller(sn string, sec int) *MqttPoller {
	if sec < 3 {
		sec = 5
	}
	return &MqttPoller{
		deviceSN: sn,
		interval: time.Duration(sec) * time.Second,
		latest:   map[string]any{},
		stopCh:   make(chan struct{}),
	}
}

func (m *MqttPoller) Start() {
	go m.loop()
}

func (m *MqttPoller) Stop() {
	select {
	case <-m.stopCh:
	default:
		close(m.stopCh)
	}
}

func (m *MqttPoller) Snapshot() map[string]any {
	m.mu.RLock()
	defer m.mu.RUnlock()
	var age *float64
	fresh := false
	if !m.lastMsgAt.IsZero() {
		a := float64(int(time.Since(m.lastMsgAt).Seconds()*10)) / 10.0
		age = &a
		fresh = a <= 30.0
	}
	var errVal any
	if m.lastErr != "" {
		errVal = m.lastErr
	}
	cp := make(map[string]any, len(m.latest))
	for k, v := range m.latest {
		cp[k] = v
	}
	return map[string]any{
		"connected":       m.connected,
		"is_fresh":        fresh,
		"data_age_sec":    age,
		"reconnect_count": m.reconnects,
		"error":           errVal,
		"data":            cp,
	}
}

func encodeStr(s string) []byte {
	b := []byte(s)
	out := make([]byte, 2+len(b))
	binary.BigEndian.PutUint16(out[:2], uint16(len(b)))
	copy(out[2:], b)
	return out
}

func encodeRemLen(n int) []byte {
	var out []byte
	for {
		d := byte(n % 128)
		n /= 128
		if n > 0 {
			d |= 0x80
		}
		out = append(out, d)
		if n == 0 {
			break
		}
	}
	return out
}

func (m *MqttPoller) loop() {
	backoff := 3 * time.Second
	for {
		select {
		case <-m.stopCh:
			return
		default:
		}
		err := m.runSession()
		m.mu.Lock()
		m.connected = false
		if err != nil {
			m.reconnects++
			m.lastErr = fmt.Sprintf("MQTT ngắt kết nối (%v), thử lại sau %ds", err, int(backoff.Seconds()))
		}
		m.mu.Unlock()

		select {
		case <-m.stopCh:
			return
		case <-time.After(backoff):
		}
		if backoff < 30*time.Second {
			backoff *= 2
		}
	}
}

func (m *MqttPoller) runSession() error {
	conn, err := net.DialTimeout("tcp", mqttBroker, 10*time.Second)
	if err != nil {
		return err
	}
	defer conn.Close()

	// CONNECT packet (MQTT 3.1.1)
	var vh bytes.Buffer
	vh.Write(encodeStr("MQTT"))
	vh.WriteByte(4)    // level 4
	vh.WriteByte(0xC2) // CleanSession + User + Pass
	vh.Write([]byte{0, 20})
	vh.Write(encodeStr(fmt.Sprintf("openwrt-hub-%s-%d", m.deviceSN, time.Now().Unix())))
	vh.Write(encodeStr(mqttUsername))
	vh.Write(encodeStr(mqttPassword))

	pkt := append([]byte{0x10}, encodeRemLen(vh.Len())...)
	pkt = append(pkt, vh.Bytes()...)
	if _, err := conn.Write(pkt); err != nil {
		return err
	}

	// Read CONNACK
	ack := make([]byte, 4)
	if _, err := io.ReadFull(conn, ack); err != nil || ack[0] != 0x20 || ack[3] != 0 {
		return fmt.Errorf("CONNACK failed")
	}

	// SUBSCRIBE reportApp/{sn}
	var sub bytes.Buffer
	sub.Write([]byte{0, 1})
	sub.Write(encodeStr("reportApp/" + m.deviceSN))
	sub.WriteByte(0)
	subPkt := append([]byte{0x82}, encodeRemLen(sub.Len())...)
	subPkt = append(subPkt, sub.Bytes()...)
	if _, err := conn.Write(subPkt); err != nil {
		return err
	}

	m.mu.Lock()
	m.connected = true
	m.lastErr = ""
	m.mu.Unlock()

	pubDone := make(chan struct{})
	defer close(pubDone)

	// Goroutine gửi lệnh đọc Modbus định kỳ
	go func() {
		cmd := buildModbusReadFrame()
		topic := encodeStr("listenApp/" + m.deviceSN)
		var pub bytes.Buffer
		pub.Write(topic)
		pub.Write(cmd)
		pubPkt := append([]byte{0x30}, encodeRemLen(pub.Len())...)
		pubPkt = append(pubPkt, pub.Bytes()...)

		_, _ = conn.Write(pubPkt)
		tk := time.NewTicker(m.interval)
		ping := time.NewTicker(15 * time.Second)
		defer tk.Stop()
		defer ping.Stop()
		for {
			select {
			case <-pubDone:
				return
			case <-m.stopCh:
				return
			case <-tk.C:
				if _, err := conn.Write(pubPkt); err != nil {
					return
				}
			case <-ping.C:
				if _, err := conn.Write([]byte{0xC0, 0x00}); err != nil {
					return
				}
			}
		}
	}()

	// Read loop
	for {
		_ = conn.SetReadDeadline(time.Now().Add(45 * time.Second))
		hdr := make([]byte, 1)
		if _, err := io.ReadFull(conn, hdr); err != nil {
			return err
		}
		remLen := 0
		mult := 1
		for {
			b := make([]byte, 1)
			if _, err := io.ReadFull(conn, b); err != nil {
				return err
			}
			remLen += int(b[0]&0x7F) * mult
			mult *= 128
			if b[0]&0x80 == 0 {
				break
			}
		}
		payload := make([]byte, remLen)
		if remLen > 0 {
			if _, err := io.ReadFull(conn, payload); err != nil {
				return err
			}
		}
		if hdr[0]>>4 == 3 && len(payload) > 2 {
			tLen := int(binary.BigEndian.Uint16(payload[:2]))
			if 2+tLen < len(payload) {
				msgBytes := payload[2+tLen:]
				if parsed := parseModbusHex(hex.EncodeToString(msgBytes)); parsed != nil {
					m.mu.Lock()
					m.latest = parsed
					m.lastMsgAt = time.Now()
					m.lastErr = ""
					m.mu.Unlock()
				}
			}
		}
	}
}
