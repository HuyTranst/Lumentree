package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"sort"
	"sync"
	"time"
)

var vnLoc = time.FixedZone("Asia/Ho_Chi_Minh", 7*3600)

func nowVN() time.Time {
	return time.Now().In(vnLoc)
}

type EvnTier struct {
	TierIndex int      `json:"tier_index"`
	TierName  string   `json:"tier_name"`
	LimitKwh  *float64 `json:"limit_kwh"`
	PriceVnd  float64  `json:"price_vnd"`
}

type HubSettings struct {
	DeviceID              string  `json:"device_id"`
	SystemPowerKw         float64 `json:"system_power_kw"`
	Timezone              string  `json:"timezone"`
	HubHost               string  `json:"hub_host"`
	HubPort               int     `json:"hub_port"`
	PollIntervalSec       int     `json:"poll_interval_sec"`
	VatPercent            float64 `json:"vat_percent"`
	CustomUnitPriceVnd    float64 `json:"custom_unit_price_vnd"`
	Theme                 string  `json:"theme"`
	NtfyEnabled           bool    `json:"ntfy_enabled"`
	NtfyServerURL         string  `json:"ntfy_server_url"`
	NtfyTopic             string  `json:"ntfy_topic"`
	NtfyToken             string  `json:"ntfy_token"`
	NtfyPriority          string  `json:"ntfy_priority"`
	PvZeroAlertEnabled    bool    `json:"pv_zero_alert_enabled"`
	PvZeroThresholdW      float64 `json:"pv_zero_threshold_w"`
	PvZeroStartHour       int     `json:"pv_zero_start_hour"`
	PvZeroEndHour         int     `json:"pv_zero_end_hour"`
	PvZeroCheckSec        int     `json:"pv_zero_check_interval_sec"`
	PvZeroConsecutive     int     `json:"pv_zero_consecutive_limit"`
	DisconnectAlertEnable bool    `json:"disconnect_alert_enabled"`
	DisconnectMinutes     int     `json:"disconnect_alert_minutes"`
	HighTempAlertEnabled  bool    `json:"high_temp_alert_enabled"`
	HighTempThresholdC    float64 `json:"high_temp_threshold_c"`
}

type DeviceRecord struct {
	DeviceID     string  `json:"device_id"`
	DeviceSN     string  `json:"device_sn"`
	Name         string  `json:"name"`
	DeviceType   string  `json:"device_type"`
	RatedPowerKw float64 `json:"rated_power_kw"`
	Timezone     string  `json:"timezone"`
	IsActive     int     `json:"is_active"`
	UpdatedAt    string  `json:"updated_at"`
}

type DailyEnergy struct {
	Date            string  `json:"date"`
	PvKwh           float64 `json:"pv_kwh"`
	GridImportKwh   float64 `json:"grid_import_kwh"`
	GridExportKwh   float64 `json:"grid_export_kwh"`
	HomeloadKwh     float64 `json:"homeload_kwh"`
	EssentialKwh    float64 `json:"essential_kwh"`
	TotalLoadKwh    float64 `json:"total_load_kwh"`
	SolarUsedKwh    float64 `json:"solar_used_kwh"`
	BatChargeKwh    float64 `json:"bat_charge_kwh"`
	BatDischargeKwh float64 `json:"bat_discharge_kwh"`
	Source          string  `json:"source"`
	UpdatedAt       string  `json:"updated_at"`
}

type PowerPoint struct {
	Timestamp  string  `json:"timestamp"`
	PvW        float64 `json:"pv_w"`
	GridW      float64 `json:"grid_w"`
	LoadW      float64 `json:"load_w"`
	EssentialW float64 `json:"essential_w"`
	BatW       float64 `json:"bat_w"`
}

type AlertRecord struct {
	ID         int    `json:"id"`
	DeviceID   string `json:"device_id"`
	AlertType  string `json:"alert_type"`
	Severity   string `json:"severity"`
	Title      string `json:"title"`
	Message    string `json:"message"`
	NtfySent   int    `json:"ntfy_sent"`
	NtfyStatus string `json:"ntfy_status"`
	Resolved   int    `json:"resolved"`
	CreatedAt  string `json:"created_at"`
	ResolvedAt string `json:"resolved_at,omitempty"`
}

type SyncLogRecord struct {
	ID              int    `json:"id"`
	DeviceID        string `json:"device_id"`
	SyncType        string `json:"sync_type"`
	StartedAt       string `json:"started_at"`
	FinishedAt      string `json:"finished_at"`
	Status          string `json:"status"`
	RecordsFetched  int    `json:"records_fetched"`
	RecordsInserted int    `json:"records_inserted"`
	RecordsUpdated  int    `json:"records_updated"`
	ErrorCount      int    `json:"error_count"`
	Message         string `json:"message"`
}

type StoreData struct {
	Settings   HubSettings             `json:"settings"`
	Tiers      []EvnTier               `json:"tiers"`
	Devices    map[string]DeviceRecord `json:"devices"`
	Daily      map[string]DailyEnergy  `json:"daily"`   // key: device_id|YYYY-MM-DD
	History    map[string][]PowerPoint `json:"history"` // key: device_id|YYYY-MM-DD
	Alerts     []AlertRecord           `json:"alerts"`
	SyncLogs   []SyncLogRecord         `json:"sync_logs"`
	NextAlertID int                    `json:"next_alert_id"`
	NextSyncID  int                    `json:"next_sync_id"`
}

type Store struct {
	mu   sync.RWMutex
	path string
	data StoreData
}

func defaultTiers() []EvnTier {
	f50 := 50.0
	f100 := 100.0
	return []EvnTier{
		{1, "Bậc 1 (0 - 50 kWh)", &f50, 1893},
		{2, "Bậc 2 (51 - 100 kWh)", &f50, 1956},
		{3, "Bậc 3 (101 - 200 kWh)", &f100, 2271},
		{4, "Bậc 4 (201 - 300 kWh)", &f100, 2860},
		{5, "Bậc 5 (301 - 400 kWh)", &f100, 3197},
		{6, "Bậc 6 (401 kWh trở lên)", nil, 3302},
	}
}

func defaultSettings() HubSettings {
	return HubSettings{
		DeviceID:              "H250521206",
		SystemPowerKw:         4.0,
		Timezone:              "Asia/Ho_Chi_Minh",
		HubHost:               "0.0.0.0",
		HubPort:               8080,
		PollIntervalSec:       5,
		VatPercent:            8.0,
		CustomUnitPriceVnd:    2500,
		Theme:                 "light",
		NtfyServerURL:         "https://ntfy.sh",
		NtfyPriority:          "high",
		PvZeroAlertEnabled:    true,
		PvZeroThresholdW:      0,
		PvZeroStartHour:       7,
		PvZeroEndHour:         17,
		PvZeroCheckSec:        180,
		PvZeroConsecutive:     10,
		DisconnectAlertEnable: true,
		DisconnectMinutes:     10,
		HighTempAlertEnabled:  true,
		HighTempThresholdC:    75,
	}
}

func NewStore(path string) *Store {
	s := &Store{
		path: path,
		data: StoreData{
			Settings:    defaultSettings(),
			Tiers:       defaultTiers(),
			Devices:     map[string]DeviceRecord{},
			Daily:       map[string]DailyEnergy{},
			History:     map[string][]PowerPoint{},
			Alerts:      []AlertRecord{},
			SyncLogs:    []SyncLogRecord{},
			NextAlertID: 1,
			NextSyncID:  1,
		},
	}
	s.load()
	if len(s.data.Devices) == 0 {
		devID := s.data.Settings.DeviceID
		s.data.Devices[devID] = DeviceRecord{
			DeviceID: devID, DeviceSN: devID, Name: "Lumentree " + devID,
			RatedPowerKw: 4.0, Timezone: "Asia/Ho_Chi_Minh", IsActive: 1,
			UpdatedAt: nowVN().Format(time.RFC3339),
		}
		_ = s.saveLocked()
	}
	return s
}

func (s *Store) load() {
	raw, err := os.ReadFile(s.path)
	if err != nil {
		return
	}
	var loaded StoreData
	if err := json.Unmarshal(raw, &loaded); err == nil {
		if loaded.Settings.DeviceID == "" {
			loaded.Settings = defaultSettings()
		}
		if len(loaded.Tiers) == 0 {
			loaded.Tiers = defaultTiers()
		}
		if loaded.Devices == nil {
			loaded.Devices = map[string]DeviceRecord{}
		}
		if loaded.Daily == nil {
			loaded.Daily = map[string]DailyEnergy{}
		}
		if loaded.History == nil {
			loaded.History = map[string][]PowerPoint{}
		}
		s.data = loaded
	}
}

func (s *Store) saveLocked() error {
	if err := os.MkdirAll(filepath.Dir(s.path), 0755); err != nil {
		return err
	}
	// Giữ tối đa 14 ngày chuỗi 5 phút để không làm đầy flash OpenWrt 6.7MB
	if len(s.data.History) > 14 {
		keys := make([]string, 0, len(s.data.History))
		for k := range s.data.History {
			keys = append(keys, k)
		}
		sort.Strings(keys)
		for len(keys) > 14 {
			delete(s.data.History, keys[0])
			keys = keys[1:]
		}
	}
	raw, err := json.Marshal(s.data)
	if err != nil {
		return err
	}
	tmp := s.path + ".tmp"
	if err := os.WriteFile(tmp, raw, 0644); err != nil {
		return err
	}
	return os.Rename(tmp, s.path)
}

func (s *Store) GetSettings() HubSettings {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.data.Settings
}

func (s *Store) GetTiers() []EvnTier {
	s.mu.RLock()
	defer s.mu.RUnlock()
	out := make([]EvnTier, len(s.data.Tiers))
	copy(out, s.data.Tiers)
	return out
}

func (s *Store) UpsertDaily(devID string, d DailyEnergy) string {
	s.mu.Lock()
	defer s.mu.Unlock()
	key := devID + "|" + d.Date
	d.UpdatedAt = nowVN().Format(time.RFC3339)
	old, exists := s.data.Daily[key]
	if !exists {
		s.data.Daily[key] = d
		_ = s.saveLocked()
		return "inserted"
	}
	if old.PvKwh == d.PvKwh && old.GridImportKwh == d.GridImportKwh && old.TotalLoadKwh == d.TotalLoadKwh && old.GridExportKwh == d.GridExportKwh {
		return "unchanged"
	}
	s.data.Daily[key] = d
	_ = s.saveLocked()
	return "updated"
}

func (s *Store) SaveDayPoints(devID, date string, pts []PowerPoint) {
	if len(pts) == 0 {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.data.History[devID+"|"+date] = pts
	_ = s.saveLocked()
}

func (s *Store) GetDayPoints(devID, date string) []PowerPoint {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.data.History[devID+"|"+date]
}

func (s *Store) GetDailyRange(devID string) []DailyEnergy {
	s.mu.RLock()
	defer s.mu.RUnlock()
	prefix := devID + "|"
	var out []DailyEnergy
	for k, v := range s.data.Daily {
		if len(k) > len(prefix) && k[:len(prefix)] == prefix {
			out = append(out, v)
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Date < out[j].Date })
	return out
}

func (s *Store) AddSyncLog(l SyncLogRecord) {
	s.mu.Lock()
	defer s.mu.Unlock()
	l.ID = s.data.NextSyncID
	s.data.NextSyncID++
	s.data.SyncLogs = append([]SyncLogRecord{l}, s.data.SyncLogs...)
	if len(s.data.SyncLogs) > 30 {
		s.data.SyncLogs = s.data.SyncLogs[:30]
	}
	_ = s.saveLocked()
}

func (s *Store) AddAlert(a AlertRecord) {
	s.mu.Lock()
	defer s.mu.Unlock()
	a.ID = s.data.NextAlertID
	a.CreatedAt = nowVN().Format(time.RFC3339)
	s.data.NextAlertID++
	s.data.Alerts = append([]AlertRecord{a}, s.data.Alerts...)
	if len(s.data.Alerts) > 50 {
		s.data.Alerts = s.data.Alerts[:50]
	}
	_ = s.saveLocked()
}

func (s *Store) ResolveAlerts(devID, alertType string) int {
	s.mu.Lock()
	defer s.mu.Unlock()
	cnt := 0
	ts := nowVN().Format(time.RFC3339)
	for i := range s.data.Alerts {
		if s.data.Alerts[i].DeviceID == devID && s.data.Alerts[i].Resolved == 0 {
			if alertType == "" || s.data.Alerts[i].AlertType == alertType {
				s.data.Alerts[i].Resolved = 1
				s.data.Alerts[i].ResolvedAt = ts
				cnt++
			}
		}
	}
	if cnt > 0 {
		_ = s.saveLocked()
	}
	return cnt
}

func (s *Store) Stats() map[string]any {
	s.mu.RLock()
	defer s.mu.RUnlock()
	var size int64
	if fi, err := os.Stat(s.path); err == nil {
		size = fi.Size()
	}
	return map[string]any{
		"db_path":    s.path,
		"size_bytes": size,
		"size_kb":    float64(size) / 1024.0,
		"counts": map[string]int{
			"devices":        len(s.data.Devices),
			"energy_daily":   len(s.data.Daily),
			"energy_history": len(s.data.History),
			"alerts":         len(s.data.Alerts),
			"sync_logs":      len(s.data.SyncLogs),
		},
	}
}
