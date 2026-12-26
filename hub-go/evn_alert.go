package main

import (
	"bytes"
	"fmt"
	"math"
	"net/http"
	"sort"
	"strings"
	"sync"
	"time"
)

type TierBreakdown struct {
	TierIndex int     `json:"tier_index"`
	TierName  string  `json:"tier_name"`
	Kwh       float64 `json:"kwh"`
	PriceVnd  int     `json:"price_vnd"`
	AmountVnd int     `json:"amount_vnd"`
}

type EvnBill struct {
	Kwh        float64         `json:"kwh"`
	Subtotal   int             `json:"subtotal_vnd"`
	VatPercent float64         `json:"vat_percent"`
	VatAmount  int             `json:"vat_amount_vnd"`
	TotalVnd   int             `json:"total_vnd"`
	Breakdown  []TierBreakdown `json:"breakdown"`
}

func calculateEvnBill(kwh, vatPercent float64, tiers []EvnTier) EvnBill {
	kwh = math.Max(0, kwh)
	sorted := make([]EvnTier, len(tiers))
	copy(sorted, tiers)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i].TierIndex < sorted[j].TierIndex })

	rem := kwh
	sub := 0.0
	var bd []TierBreakdown
	for _, t := range sorted {
		if rem <= 0 {
			break
		}
		used := rem
		if t.LimitKwh != nil && *t.LimitKwh < used {
			used = *t.LimitKwh
		}
		amt := used * t.PriceVnd
		sub += amt
		rem -= used
		bd = append(bd, TierBreakdown{
			TierIndex: t.TierIndex,
			TierName:  t.TierName,
			Kwh:       math.Round(used*100) / 100,
			PriceVnd:  int(math.Round(t.PriceVnd)),
			AmountVnd: int(math.Round(amt)),
		})
	}
	vatAmt := sub * (vatPercent / 100.0)
	return EvnBill{
		Kwh:        math.Round(kwh*100) / 100,
		Subtotal:   int(math.Round(sub)),
		VatPercent: vatPercent,
		VatAmount:  int(math.Round(vatAmt)),
		TotalVnd:   int(math.Round(sub + vatAmt)),
		Breakdown:  bd,
	}
}

type AlertMonitor struct {
	mu           sync.Mutex
	store        *Store
	getSnap      func() map[string]any
	pvZeroStreak int
	pvIncident   bool
	lastCheckAt  string
}

func NewAlertMonitor(store *Store, getSnap func() map[string]any) *AlertMonitor {
	return &AlertMonitor{store: store, getSnap: getSnap}
}

func (a *AlertMonitor) State() map[string]any {
	a.mu.Lock()
	defer a.mu.Unlock()
	return map[string]any{
		"pv_zero_streak":          a.pvZeroStreak,
		"pv_zero_active_incident": a.pvIncident,
		"last_pv_check_at":        a.lastCheckAt,
	}
}

func (a *AlertMonitor) SendNtfy(title, msg, prio, tags string, force bool) (bool, string) {
	cfg := a.store.GetSettings()
	if !force && !cfg.NtfyEnabled {
		return false, "ntfy chưa bật"
	}
	srv := strings.TrimRight(strings.TrimSpace(cfg.NtfyServerURL), "/")
	topic := strings.TrimLeft(strings.TrimSpace(cfg.NtfyTopic), "/")
	if srv == "" || topic == "" {
		return false, "Thiếu Server URL hoặc Topic"
	}
	req, err := http.NewRequest("POST", srv+"/"+topic, bytes.NewBufferString(msg))
	if err != nil {
		return false, err.Error()
	}
	req.Header.Set("Title", title)
	if prio != "" {
		req.Header.Set("Priority", prio)
	}
	if tags != "" {
		req.Header.Set("Tags", tags)
	}
	if cfg.NtfyToken != "" {
		req.Header.Set("Authorization", "Bearer "+cfg.NtfyToken)
	}
	client := &http.Client{Timeout: 12 * time.Second}
	resp, err := client.Do(req)
	if err != nil {
		return false, err.Error()
	}
	defer resp.Body.Close()
	return resp.StatusCode >= 200 && resp.StatusCode < 300, fmt.Sprintf("HTTP %d", resp.StatusCode)
}

func (a *AlertMonitor) Start() {
	go func() {
		tk := time.NewTicker(180 * time.Second)
		defer tk.Stop()
		for range tk.C {
			a.CheckPV()
		}
	}()
}

func (a *AlertMonitor) CheckPV() {
	cfg := a.store.GetSettings()
	if !cfg.PvZeroAlertEnabled {
		return
	}
	now := nowVN()
	if now.Hour() < cfg.PvZeroStartHour || now.Hour() >= cfg.PvZeroEndHour {
		a.mu.Lock()
		a.pvZeroStreak = 0
		a.mu.Unlock()
		return
	}
	snap := a.getSnap()
	conn, _ := snap["connected"].(bool)
	fresh, _ := snap["is_fresh"].(bool)
	if !conn || !fresh {
		return
	}
	data, _ := snap["data"].(map[string]any)
	pvPtr, ok := data["pv_power_w"].(*float64)
	if !ok || pvPtr == nil {
		return
	}
	pv := *pvPtr

	a.mu.Lock()
	defer a.mu.Unlock()
	a.lastCheckAt = now.Format(time.RFC3339)
	if pv <= cfg.PvZeroThresholdW {
		a.pvZeroStreak++
		if a.pvZeroStreak >= cfg.PvZeroConsecutive && !a.pvIncident {
			a.pvIncident = true
			title := "CẢNH BÁO BIẾN TẦN LUMENTREE"
			msg := fmt.Sprintf("CẢNH BÁO BIẾN TẦN LUMENTREE\nThiết bị: %s\nThời gian: %s\nTình trạng: Công suất PV = %.0f W liên tục %d lần kiểm tra.",
				cfg.DeviceID, now.Format("15:04 02/01/2006"), pv, a.pvZeroStreak)
			ok, st := a.SendNtfy(title, msg, "urgent", "rotating_light", false)
			sent := 0
			if ok {
				sent = 1
			}
			a.store.AddAlert(AlertRecord{
				DeviceID: cfg.DeviceID, AlertType: "pv_zero", Severity: "critical",
				Title: title, Message: msg, NtfySent: sent, NtfyStatus: st,
			})
		}
	} else {
		was := a.pvIncident
		a.pvZeroStreak = 0
		a.pvIncident = false
		if was {
			a.store.ResolveAlerts(cfg.DeviceID, "pv_zero")
			a.SendNtfy("PHỤC HỒI SẢN LƯỢNG LUMENTREE",
				fmt.Sprintf("Thiết bị %s đã phát PV trở lại: %.0f W", cfg.DeviceID, pv),
				"default", "white_check_mark", false)
		}
	}
}
