package main

import (
	"embed"
	"encoding/json"
	"flag"
	"fmt"
	"io/fs"
	"log"
	"math"
	"net/http"
	"sort"
	"strconv"
	"sync"
	"time"
)

//go:embed web/*
var embeddedWeb embed.FS

type HubApp struct {
	store     *Store
	mqttMu    sync.Mutex
	mqtt      *MqttPoller
	alert     *AlertMonitor
	syncMu    sync.Mutex
	syncing   bool
	startedAt time.Time
}

func (h *HubApp) getMqtt() *MqttPoller {
	h.mqttMu.Lock()
	defer h.mqttMu.Unlock()
	return h.mqtt
}

func (h *HubApp) configureDevice(devID string) {
	c := NewLumentreeClient(devID)
	sn := devID
	if err := c.Authenticate(); err == nil {
		c.FetchDeviceInfo()
		sn = c.DeviceSN
		h.store.mu.Lock()
		h.store.data.Devices[devID] = DeviceRecord{
			DeviceID: devID, DeviceSN: sn, Name: "Lumentree " + devID,
			DeviceType: c.DeviceType, RatedPowerKw: h.store.data.Settings.SystemPowerKw,
			Timezone: "Asia/Ho_Chi_Minh", IsActive: 1, UpdatedAt: nowVN().Format(time.RFC3339),
		}
		_ = h.store.saveLocked()
		h.store.mu.Unlock()
	}

	h.mqttMu.Lock()
	if h.mqtt != nil {
		h.mqtt.Stop()
	}
	h.mqtt = NewMqttPoller(sn, h.store.GetSettings().PollIntervalSec)
	h.mqtt.Start()
	h.mqttMu.Unlock()
}

func (h *HubApp) syncLast3Months(syncType string) {
	h.syncMu.Lock()
	if h.syncing {
		h.syncMu.Unlock()
		return
	}
	h.syncing = true
	h.syncMu.Unlock()
	defer func() {
		h.syncMu.Lock()
		h.syncing = false
		h.syncMu.Unlock()
	}()

	started := nowVN().Format(time.RFC3339)
	cfg := h.store.GetSettings()
	devID := cfg.DeviceID
	client := NewLumentreeClient(devID)

	fetched, inserted, updated, errs := 0, 0, 0, 0
	status := "success"
	msg := ""

	if err := client.Authenticate(); err != nil {
		status = "error"
		errs++
		msg = err.Error()
	} else {
		client.FetchDeviceInfo()
		today := nowVN()
		todayStr := today.Format("2006-01-02")

		// 3 tháng gần nhất
		y, m := today.Year(), int(today.Month())
		type ym struct{ y, m int }
		var months []ym
		for i := 0; i < 3; i++ {
			months = append(months, ym{y, m})
			m--
			if m == 0 {
				m = 12
				y--
			}
		}

		// Dùng /lesvr/getAllDayData cho từng ngày (vì /lesvr/getMonthData của Lumentree luôn trả về tháng hiện tại)
		var datesToFetch []string
		for _, item := range months {
			daysInMonth := time.Date(item.y, time.Month(item.m)+1, 0, 0, 0, 0, 0, vnLoc).Day()
			lastDay := daysInMonth
			if item.y == today.Year() && item.m == int(today.Month()) {
				lastDay = today.Day()
			}
			for day := 1; day <= lastDay; day++ {
				dStr := fmt.Sprintf("%04d-%02d-%02d", item.y, item.m, day)
				fetched++
				dTime, _ := time.ParseInLocation("2006-01-02", dStr, vnLoc)
				isRecent := today.Sub(dTime) <= 48*time.Hour
				h.store.mu.RLock()
				old, exists := h.store.data.Daily[devID+"|"+dStr]
				h.store.mu.RUnlock()
				if dStr == todayStr || isRecent || !exists || old.Source != "getAllDayData" {
					datesToFetch = append(datesToFetch, dStr)
				}
			}
		}

		// Worker pool 6 luồng tải song song nhanh và nhẹ cho OpenWrt
		jobs := make(chan string, len(datesToFetch))
		for _, d := range datesToFetch {
			jobs <- d
		}
		close(jobs)

		var wg sync.WaitGroup
		var statMu sync.Mutex
		workers := 6
		if len(datesToFetch) < workers {
			workers = len(datesToFetch)
		}
		for w := 0; w < workers; w++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				wc := NewLumentreeClient(devID)
				wc.Token = client.Token
				wc.DeviceSN = client.DeviceSN
				for dStr := range jobs {
					detail, pts, err := wc.GetDayDetail(dStr)
					if err != nil {
						statMu.Lock()
						errs++
						statMu.Unlock()
						continue
					}
					act := h.store.UpsertDaily(devID, detail)
					dTime, _ := time.ParseInLocation("2006-01-02", dStr, vnLoc)
					if dStr == todayStr || today.Sub(dTime) <= 48*time.Hour {
						h.store.SaveDayPoints(devID, dStr, pts)
					}
					statMu.Lock()
					if act == "inserted" {
						inserted++
					} else if act == "updated" {
						updated++
					}
					statMu.Unlock()
				}
			}()
		}
		wg.Wait()
		msg = fmt.Sprintf("Đồng bộ 3 tháng (getAllDayData) xong: kiểm tra %d, tải %d, mới %d, cập nhật %d.", fetched, len(datesToFetch), inserted, updated)
	}

	h.store.AddSyncLog(SyncLogRecord{
		DeviceID: devID, SyncType: syncType, StartedAt: started,
		FinishedAt: nowVN().Format(time.RFC3339), Status: status,
		RecordsFetched: fetched, RecordsInserted: inserted, RecordsUpdated: updated,
		ErrorCount: errs, Message: msg,
	})
}

func writeJSON(w http.ResponseWriter, code int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Access-Control-Allow-Origin", "*")
	w.Header().Set("Access-Control-Allow-Methods", "GET, POST, OPTIONS")
	w.Header().Set("Access-Control-Allow-Headers", "Content-Type")
	w.WriteHeader(code)
	_ = json.NewEncoder(w).Encode(v)
}

func (h *HubApp) buildMonthlyEconomics(rangeN int, customPrice float64) ([]map[string]any, map[string]any, int) {
	cfg := h.store.GetSettings()
	tiers := h.store.GetTiers()
	daily := h.store.GetDailyRange(cfg.DeviceID)

	grouped := map[string][]DailyEnergy{}
	var ymKeys []string
	for _, d := range daily {
		ym := d.Date[:7]
		if _, ok := grouped[ym]; !ok {
			ymKeys = append(ymKeys, ym)
		}
		grouped[ym] = append(grouped[ym], d)
	}
	sort.Strings(ymKeys)

	var allMonths []map[string]any
	lifetime := 0
	for _, ym := range ymKeys {
		rows := grouped[ym]
		var pv, gIn, gOut, load, bC, bD float64
		for _, r := range rows {
			pv += r.PvKwh
			gIn += r.GridImportKwh
			gOut += r.GridExportKwh
			load += r.TotalLoadKwh
			bC += r.BatChargeKwh
			bD += r.BatDischargeKwh
		}
		solUsed := math.Max(0, load-gIn-bD)
		evnBill := calculateEvnBill(gIn, cfg.VatPercent, tiers)
		baseBill := calculateEvnBill(load, cfg.VatPercent, tiers)
		sav := baseBill.TotalVnd - evnBill.TotalVnd
		if sav < 0 {
			sav = 0
		}
		lifetime += sav
		custSav := int(math.Round(solUsed * customPrice * (1.0 + cfg.VatPercent/100.0)))
		allMonths = append(allMonths, map[string]any{
			"year_month":        ym,
			"days_count":        len(rows),
			"pv_kwh":            math.Round(pv*100) / 100,
			"solar_used_kwh":    math.Round(solUsed*100) / 100,
			"grid_import_kwh":   math.Round(gIn*100) / 100,
			"grid_export_kwh":   math.Round(gOut*100) / 100,
			"total_load_kwh":    math.Round(load*100) / 100,
			"bat_charge_kwh":    math.Round(bC*100) / 100,
			"bat_discharge_kwh": math.Round(bD*100) / 100,
			"evn_bill":          evnBill,
			"baseline_bill_vnd": baseBill.TotalVnd,
			"savings_vnd":       sav,
			"custom_calc": map[string]any{
				"unit_price_vnd": int(customPrice),
				"savings_vnd":    custSav,
			},
		})
	}

	if rangeN > 0 && len(allMonths) > rangeN {
		allMonths = allMonths[len(allMonths)-rangeN:]
	}

	var tPv, tSol, tIn, tOut, tLoad float64
	var tEvn, tBase, tSav, tCust int
	for _, m := range allMonths {
		tPv += m["pv_kwh"].(float64)
		tSol += m["solar_used_kwh"].(float64)
		tIn += m["grid_import_kwh"].(float64)
		tOut += m["grid_export_kwh"].(float64)
		tLoad += m["total_load_kwh"].(float64)
		tEvn += m["evn_bill"].(EvnBill).TotalVnd
		tBase += m["baseline_bill_vnd"].(int)
		tSav += m["savings_vnd"].(int)
		tCust += m["custom_calc"].(map[string]any)["savings_vnd"].(int)
	}
	totals := map[string]any{
		"pv_kwh":             math.Round(tPv*100) / 100,
		"solar_used_kwh":     math.Round(tSol*100) / 100,
		"grid_import_kwh":    math.Round(tIn*100) / 100,
		"grid_export_kwh":    math.Round(tOut*100) / 100,
		"total_load_kwh":     math.Round(tLoad*100) / 100,
		"evn_bill_vnd":       tEvn,
		"baseline_bill_vnd":  tBase,
		"savings_vnd":        tSav,
		"custom_savings_vnd": tCust,
	}
	return allMonths, totals, lifetime
}

func main() {
	port := flag.Int("port", 8080, "HTTP port")
	dataPath := flag.String("data", "/etc/lumentree-hub/store.json", "Store file path")
	flag.Parse()

	store := NewStore(*dataPath)
	app := &HubApp{store: store, startedAt: time.Now()}
	app.alert = NewAlertMonitor(store, func() map[string]any {
		if m := app.getMqtt(); m != nil {
			return m.Snapshot()
		}
		return map[string]any{"connected": false, "is_fresh": false, "data": map[string]any{}}
	})

	app.configureDevice(store.GetSettings().DeviceID)
	app.alert.Start()

	// Scheduler: đồng bộ khi khởi động + mỗi ngày 00:15 + hôm nay mỗi 5 phút
	go func() {
		time.Sleep(2 * time.Second)
		app.syncLast3Months("startup_3months")
		lastDaily := ""
		lastToday := time.Now()
		for range time.Tick(30 * time.Second) {
			now := nowVN()
			dStr := now.Format("2006-01-02")
			if now.Hour() == 0 && now.Minute() >= 15 && lastDaily != dStr {
				app.syncLast3Months("daily_auto")
				lastDaily = dStr
			}
			if time.Since(lastToday) >= 5*time.Minute {
				lastToday = time.Now()
				cfg := store.GetSettings()
				c := NewLumentreeClient(cfg.DeviceID)
				if err := c.Authenticate(); err == nil {
					c.FetchDeviceInfo()
					if detail, pts, err := c.GetDayDetail(dStr); err == nil {
						store.UpsertDaily(cfg.DeviceID, detail)
						store.SaveDayPoints(cfg.DeviceID, dStr, pts)
					}
				}
			}
		}
	}()

	mux := http.NewServeMux()
	webSub, _ := fs.Sub(embeddedWeb, "web")
	fileSrv := http.FileServer(http.FS(webSub))

	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if r.Method == "OPTIONS" {
			writeJSON(w, 204, map[string]any{})
			return
		}
		p := r.URL.Path
		cfg := store.GetSettings()
		m := app.getMqtt()
		snap := map[string]any{"connected": false, "is_fresh": false, "data": map[string]any{}}
		if m != nil {
			snap = m.Snapshot()
		}

		switch p {
		case "/api/health":
			writeJSON(w, 200, map[string]any{
				"ok":             true,
				"status":         "running",
				"hub_time":       nowVN().Format(time.RFC3339),
				"uptime_sec":     int(time.Since(app.startedAt).Seconds()),
				"device_id":      cfg.DeviceID,
				"mqtt_connected": snap["connected"],
				"mqtt_fresh":     snap["is_fresh"],
				"syncing":        app.syncing,
				"database":       store.Stats(),
			})
		case "/api/realtime":
			writeJSON(w, 200, map[string]any{
				"ok": true, "device_id": cfg.DeviceID,
				"connected": snap["connected"], "is_fresh": snap["is_fresh"],
				"data_age_sec": snap["data_age_sec"], "error": snap["error"], "data": snap["data"],
			})
		case "/api/dashboard":
			todayStr := nowVN().Format("2006-01-02")
			store.mu.RLock()
			td := store.data.Daily[cfg.DeviceID+"|"+todayStr]
			dev := store.data.Devices[cfg.DeviceID]
			var activeAlerts []AlertRecord
			for _, al := range store.data.Alerts {
				if al.DeviceID == cfg.DeviceID && al.Resolved == 0 {
					activeAlerts = append(activeAlerts, al)
				}
			}
			store.mu.RUnlock()
			if td.Date == "" {
				td.Date = todayStr
			}
			writeJSON(w, 200, map[string]any{
				"ok": true, "hub_time": nowVN().Format(time.RFC3339),
				"device": dev, "realtime": snap, "today": td,
				"today_series": store.GetDayPoints(cfg.DeviceID, todayStr),
				"alerts_active": activeAlerts, "monitor": app.alert.State(),
			})
		case "/api/history/day":
			d := r.URL.Query().Get("date")
			if d == "" {
				d = nowVN().Format("2006-01-02")
			}
			writeJSON(w, 200, map[string]any{"ok": true, "date": d, "points": store.GetDayPoints(cfg.DeviceID, d)})
		case "/api/history/months":
			rng, _ := strconv.Atoi(r.URL.Query().Get("range"))
			if rng <= 0 {
				rng = 3
			}
			months, _, _ := app.buildMonthlyEconomics(rng, cfg.CustomUnitPriceVnd)
			writeJSON(w, 200, map[string]any{"ok": true, "months": months})
		case "/api/analytics/evn":
			rng, _ := strconv.Atoi(r.URL.Query().Get("range"))
			if rng <= 0 {
				rng = 12
			}
			cp, _ := strconv.ParseFloat(r.URL.Query().Get("custom_price"), 64)
			if cp <= 0 {
				cp = cfg.CustomUnitPriceVnd
			}
			months, totals, life := app.buildMonthlyEconomics(rng, cp)
			writeJSON(w, 200, map[string]any{
				"ok": true, "months": months, "totals": totals,
				"lifetime_savings_vnd": life, "vat_percent": cfg.VatPercent,
			})
		case "/api/settings":
			if r.Method == "GET" {
				writeJSON(w, 200, map[string]any{"ok": true, "settings": cfg, "tiers": store.GetTiers()})
				return
			}
			var body map[string]any
			_ = json.NewDecoder(r.Body).Decode(&body)
			oldDev := cfg.DeviceID
			rawBody, _ := json.Marshal(body)
			store.mu.Lock()
			_ = json.Unmarshal(rawBody, &store.data.Settings)
			_ = store.saveLocked()
			newCfg := store.data.Settings
			store.mu.Unlock()
			if newCfg.DeviceID != "" && newCfg.DeviceID != oldDev {
				app.configureDevice(newCfg.DeviceID)
			}
			writeJSON(w, 200, map[string]any{"ok": true, "settings": newCfg})
		case "/api/evn-tariff":
			if r.Method == "GET" {
				writeJSON(w, 200, map[string]any{"ok": true, "vat_percent": cfg.VatPercent, "tiers": store.GetTiers()})
				return
			}
			var body struct {
				VatPercent float64   `json:"vat_percent"`
				Tiers      []EvnTier `json:"tiers"`
			}
			_ = json.NewDecoder(r.Body).Decode(&body)
			store.mu.Lock()
			if len(body.Tiers) > 0 {
				store.data.Tiers = body.Tiers
			}
			if body.VatPercent >= 0 {
				store.data.Settings.VatPercent = body.VatPercent
			}
			_ = store.saveLocked()
			store.mu.Unlock()
			writeJSON(w, 200, map[string]any{"ok": true, "tiers": store.GetTiers()})
		case "/api/sync/trigger":
			go app.syncLast3Months("manual")
			writeJSON(w, 200, map[string]any{"ok": true, "message": "Đã bắt đầu đồng bộ dữ liệu 3 tháng ở chế độ nền."})
		case "/api/sync/logs":
			store.mu.RLock()
			logs := store.data.SyncLogs
			store.mu.RUnlock()
			writeJSON(w, 200, map[string]any{"ok": true, "syncing": app.syncing, "logs": logs})
		case "/api/alerts":
			store.mu.RLock()
			als := store.data.Alerts
			store.mu.RUnlock()
			writeJSON(w, 200, map[string]any{"ok": true, "alerts": als})
		case "/api/alerts/test-ntfy":
			ok, st := app.alert.SendNtfy("Lumentree Solar Hub - Test",
				fmt.Sprintf("KIỂM TRA KẾT NỐI NTFY\nThiết bị: %s\nThời gian: %s", cfg.DeviceID, nowVN().Format("15:04 02/01/2006")),
				"default", "white_check_mark", true)
			if ok {
				writeJSON(w, 200, map[string]any{"ok": true, "status": "Đã gửi thành công (" + st + ")"})
			} else {
				writeJSON(w, 400, map[string]any{"ok": false, "error": st})
			}
		case "/api/alerts/ack":
			cnt := store.ResolveAlerts(cfg.DeviceID, "")
			writeJSON(w, 200, map[string]any{"ok": true, "resolved_count": cnt})
		case "/api/database/stats":
			writeJSON(w, 200, map[string]any{"ok": true, "database": store.Stats()})
		case "/api/database/vacuum":
			writeJSON(w, 200, map[string]any{"ok": true, "database": store.Stats()})
		default:
			fileSrv.ServeHTTP(w, r)
		}
	})

	addr := fmt.Sprintf(":%d", *port)
	log.Printf("Lumentree Solar Hub (OpenWrt Go) listening on %s (data=%s)", addr, *dataPath)
	if err := http.ListenAndServe(addr, mux); err != nil {
		log.Fatal(err)
	}
}
