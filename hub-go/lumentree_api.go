package main

import (
	"encoding/json"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"strings"
	"time"
)

const lumentreeBaseURL = "http://lesvr.suntcn.com"

type LumentreeClient struct {
	DeviceID   string
	DeviceSN   string
	DeviceType string
	Token      string
	http       *http.Client
}

func NewLumentreeClient(deviceID string) *LumentreeClient {
	return &LumentreeClient{
		DeviceID: strings.TrimSpace(deviceID),
		DeviceSN: strings.TrimSpace(deviceID),
		http:     &http.Client{Timeout: 15 * time.Second},
	}
}

func (c *LumentreeClient) doReq(method, endpoint string, form url.Values, auth bool) (map[string]any, error) {
	if auth && c.Token == "" {
		if err := c.Authenticate(); err != nil {
			return nil, err
		}
	}
	var body io.Reader
	if form != nil && method == "POST" {
		body = strings.NewReader(form.Encode())
	}
	req, err := http.NewRequest(method, lumentreeBaseURL+endpoint, body)
	if err != nil {
		return nil, err
	}
	req.Header.Set("versionCode", "1.6.3")
	req.Header.Set("platform", "2")
	req.Header.Set("wifiStatus", "1")
	req.Header.Set("Accept", "application/json, text/plain, */*")
	if form != nil && method == "POST" {
		req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
		req.Header.Set("source", "2")
	}
	if auth {
		req.Header.Set("Authorization", c.Token)
	}
	resp, err := c.http.Do(req)
	if err != nil {
		return nil, err
	}
	defer resp.Body.Close()
	raw, _ := io.ReadAll(resp.Body)
	var payload map[string]any
	if err := json.Unmarshal(raw, &payload); err != nil {
		return nil, err
	}
	return payload, nil
}

func (c *LumentreeClient) Authenticate() error {
	tResp, err := c.doReq("GET", "/lesvr/getServerTime", nil, false)
	if err != nil {
		return err
	}
	data, _ := tResp["data"].(map[string]any)
	st := fmt.Sprintf("%.0f", toFloat(data["serverTime"]))
	if st == "0" {
		return fmt.Errorf("không lấy được serverTime")
	}
	form := url.Values{}
	form.Set("deviceIds", c.DeviceID)
	form.Set("serverTime", st)
	tkResp, err := c.doReq("POST", "/lesvr/shareDevices", form, false)
	if err != nil {
		return err
	}
	tkData, _ := tkResp["data"].(map[string]any)
	tk, _ := tkData["token"].(string)
	if tk == "" {
		return fmt.Errorf("không lấy được token cho Device ID %s", c.DeviceID)
	}
	c.Token = tk
	return nil
}

func (c *LumentreeClient) FetchDeviceInfo() {
	ep := fmt.Sprintf("/lesvr/deviceManage?page=1&snName=%s", url.QueryEscape(c.DeviceID))
	resp, err := c.doReq("POST", ep, nil, true)
	if err != nil {
		return
	}
	data, _ := resp["data"].(map[string]any)
	devs, _ := data["devices"].([]any)
	if len(devs) > 0 {
		if d, ok := devs[0].(map[string]any); ok {
			if sn, ok := d["deviceId"].(string); ok && sn != "" {
				c.DeviceSN = sn
			}
			if dt, ok := d["deviceType"].(string); ok {
				c.DeviceType = dt
			}
		}
	}
}

func (c *LumentreeClient) GetMonthData(year, month int) map[string][]float64 {
	ep := fmt.Sprintf("/lesvr/getMonthData?deviceId=%s&year=%d&month=%d", url.QueryEscape(c.DeviceSN), year, month)
	resp, err := c.doReq("GET", ep, nil, true)
	out := map[string][]float64{}
	if err != nil {
		return out
	}
	data, _ := resp["data"].(map[string]any)
	for _, k := range []string{"pv", "grid", "homeload", "essentialLoad", "bat", "batF"} {
		item, _ := data[k].(map[string]any)
		arr, _ := item["tableValueInfo"].([]any)
		vals := make([]float64, len(arr))
		for i, v := range arr {
			vals[i] = math.Round((toFloat(v)/10.0)*1000) / 1000
		}
		out[k] = vals
	}
	return out
}

func (c *LumentreeClient) GetDayDetail(dateStr string) (DailyEnergy, []PowerPoint, error) {
	ep := fmt.Sprintf("/lesvr/getAllDayData?deviceId=%s&queryDate=%s", url.QueryEscape(c.DeviceSN), dateStr)
	resp, err := c.doReq("GET", ep, nil, true)
	sum := DailyEnergy{Date: dateStr, Source: "getAllDayData"}
	if err != nil {
		return sum, nil, err
	}
	if toFloat(resp["returnValue"]) != 1 {
		return sum, nil, fmt.Errorf("api error: %v", resp["msg"])
	}
	data, _ := resp["data"].(map[string]any)
	tp, _ := data["titleParams"].([]any)
	series := map[string][]float64{}
	maxLen := 0

	for _, rawItem := range tp {
		item, ok := rawItem.(map[string]any)
		if !ok {
			continue
		}
		key, _ := item["tableKey"].(string)
		valKwh := math.Round((toFloat(item["tableValue"])/10.0)*1000) / 1000
		switch key {
		case "pv":
			sum.PvKwh = valKwh
		case "grid":
			sum.GridImportKwh = valKwh
		case "homeload":
			sum.HomeloadKwh = valKwh
		case "essentialLoad":
			sum.EssentialKwh = valKwh
		case "bat":
			sum.BatChargeKwh = valKwh
		case "batF":
			sum.BatDischargeKwh = valKwh
		}
		if arr, ok := item["tableValueInfo"].([]any); ok && key != "" {
			vals := make([]float64, len(arr))
			for i, x := range arr {
				vals[i] = toFloat(x)
			}
			series[key] = vals
			if len(vals) > maxLen {
				maxLen = len(vals)
			}
		}
	}

	if gridArr, ok := series["grid"]; ok {
		var exp float64
		for _, w := range gridArr {
			if w < 0 {
				exp += (-w) * (5.0 / 60.0) / 1000.0
			}
		}
		sum.GridExportKwh = math.Round(exp*1000) / 1000
	}
	sum.TotalLoadKwh = math.Round((sum.HomeloadKwh+sum.EssentialKwh)*1000) / 1000
	sum.SolarUsedKwh = math.Round(math.Max(0, sum.TotalLoadKwh-sum.GridImportKwh-sum.BatDischargeKwh)*1000) / 1000

	var pts []PowerPoint
	if maxLen > 0 {
		base, _ := time.Parse("2006-01-02", dateStr)
		if maxLen > 288 {
			maxLen = 288
		}
		for i := 0; i < maxLen; i++ {
			ts := base.Add(time.Duration(i*5) * time.Minute).Format("2006-01-02 15:04:00")
			pts = append(pts, PowerPoint{
				Timestamp:  ts,
				PvW:        idxOrZero(series["pv"], i),
				GridW:      idxOrZero(series["grid"], i),
				LoadW:      idxOrZero(series["homeload"], i),
				EssentialW: idxOrZero(series["essentialLoad"], i),
				BatW:       idxOrZero(series["bat"], i),
			})
		}
	}
	return sum, pts, nil
}

func idxOrZero(arr []float64, i int) float64 {
	if i < len(arr) {
		return arr[i]
	}
	return 0
}

func toFloat(v any) float64 {
	switch x := v.(type) {
	case float64:
		if math.IsNaN(x) || math.IsInf(x, 0) {
			return 0
		}
		return x
	case int:
		return float64(x)
	default:
		return 0
	}
}
