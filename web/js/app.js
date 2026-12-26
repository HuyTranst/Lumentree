/* Solar Energy Pro - Client JS cho OpenWrt Local Hub */
const $ = (id) => document.getElementById(id);

const fmtVnd = (n) => `${Math.round(Number(n || 0)).toLocaleString("vi-VN")} đ`;
const fmtKwh = (n) => `${Number(n || 0).toFixed(2)} kWh`;
const fmtW = (n) => (n === null || n === undefined ? "Không hỗ trợ" : `${Math.round(Number(n))} W`);

let currentTiers = [];

function showToast(msg) {
  const el = $("toast");
  el.textContent = msg;
  el.classList.remove("hidden");
  clearTimeout(window._toastTimer);
  window._toastTimer = setTimeout(() => el.classList.add("hidden"), 3200);
}

function applyTheme(theme) {
  const meta = document.querySelector('meta[name="color-scheme"]');
  if (theme === "light" || theme === "dark") {
    meta.content = theme;
    try { localStorage.setItem("color-scheme", theme); } catch (e) {}
  } else {
    meta.content = "light dark";
    try { localStorage.removeItem("color-scheme"); } catch (e) {}
  }
}

async function apiGet(path) {
  const res = await fetch(path);
  return res.json();
}

async function apiPost(path, body) {
  const res = await fetch(path, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify(body || {}),
  });
  return res.json();
}

/* ---------- Navigation Floating Dock ---------- */
document.querySelectorAll(".dock-btn").forEach((btn) => {
  btn.addEventListener("click", () => {
    const tabId = btn.dataset.tab;
    document.querySelectorAll(".dock-btn").forEach((b) => {
      b.classList.toggle("active", b === btn);
      b.setAttribute("aria-selected", b === btn ? "true" : "false");
    });
    document.querySelectorAll(".tab-panel").forEach((p) => {
      p.classList.toggle("active", p.id === tabId);
    });
    if (tabId === "tab-data") loadDataTab();
    if (tabId === "tab-calc") loadCalcTab();
    if (tabId === "tab-settings") loadSettingsTab();
  });
});

/* ---------- SVG Line Chart (5-min Power Series) ---------- */
function renderPowerChart(containerId, points) {
  const box = $(containerId);
  if (!points || points.length === 0) {
    box.innerHTML = `<div class="sub" style="padding:24px;text-align:center;">Chưa có dữ liệu công suất chi tiết cho ngày này.</div>`;
    return;
  }
  const w = 720, h = 210, pad = 28;
  const maxVal = Math.max(
    500,
    ...points.map((p) => Math.max(Number(p.pv_w || 0), Number(p.load_w || 0), Math.abs(Number(p.grid_w || 0))))
  );
  const xAt = (i) => pad + (i / Math.max(1, points.length - 1)) * (w - pad * 2);
  const yAt = (v) => h - pad - (Math.max(0, Number(v || 0)) / maxVal) * (h - pad * 2);

  const pathOf = (key) =>
    points.map((p, i) => `${i === 0 ? "M" : "L"}${xAt(i).toFixed(1)},${yAt(p[key]).toFixed(1)}`).join(" ");

  box.innerHTML = `
    <svg viewBox="0 0 ${w} ${h}">
      <line x1="${pad}" y1="${h - pad}" x2="${w - pad}" y2="${h - pad}" stroke="var(--border)" />
      <line x1="${pad}" y1="${pad}" x2="${pad}" y2="${h - pad}" stroke="var(--border)" />
      <text x="${pad + 4}" y="${pad + 10}" font-size="11" fill="var(--text-muted)">${Math.round(maxVal)} W</text>
      <text x="${pad + 4}" y="${h - pad - 4}" font-size="11" fill="var(--text-muted)">0 W</text>
      <path d="${pathOf("grid_w")}" fill="none" stroke="#f97316" stroke-width="1.8" opacity="0.85" />
      <path d="${pathOf("load_w")}" fill="none" stroke="#16a34a" stroke-width="2" />
      <path d="${pathOf("pv_w")}" fill="none" stroke="#eab308" stroke-width="2.4" />
    </svg>
  `;
}

/* ---------- SVG Bar Chart (Months Comparison) ---------- */
function renderMonthsBarChart(containerId, months) {
  const box = $(containerId);
  if (!months || months.length === 0) {
    box.innerHTML = `<div class="sub" style="padding:24px;text-align:center;">Chưa có dữ liệu tháng.</div>`;
    return;
  }
  const w = 720, h = 220, pad = 34;
  const maxKwh = Math.max(10, ...months.map((m) => Math.max(m.pv_kwh, m.grid_import_kwh, m.total_load_kwh)));
  const groupW = (w - pad * 2) / months.length;
  const barW = Math.min(22, groupW / 4.2);

  let bars = "";
  months.forEach((m, i) => {
    const gx = pad + i * groupW + groupW * 0.15;
    const hPv = (m.pv_kwh / maxKwh) * (h - pad * 2);
    const hGrid = (m.grid_import_kwh / maxKwh) * (h - pad * 2);
    const hLoad = (m.total_load_kwh / maxKwh) * (h - pad * 2);
    bars += `
      <rect x="${gx}" y="${h - pad - hPv}" width="${barW}" height="${hPv}" rx="4" fill="#eab308"><title>PV: ${m.pv_kwh} kWh</title></rect>
      <rect x="${gx + barW + 3}" y="${h - pad - hLoad}" width="${barW}" height="${hLoad}" rx="4" fill="#16a34a"><title>Tải: ${m.total_load_kwh} kWh</title></rect>
      <rect x="${gx + (barW + 3) * 2}" y="${h - pad - hGrid}" width="${barW}" height="${hGrid}" rx="4" fill="#f97316"><title>EVN: ${m.grid_import_kwh} kWh</title></rect>
      <text x="${gx + barW * 1.5}" y="${h - 10}" text-anchor="middle" font-size="11" fill="var(--text-muted)">${m.year_month}</text>
    `;
  });

  box.innerHTML = `
    <svg viewBox="0 0 ${w} ${h}">
      <line x1="${pad}" y1="${h - pad}" x2="${w - pad}" y2="${h - pad}" stroke="var(--border)" />
      ${bars}
    </svg>
  `;
}

/* ---------- Dashboard Polling ---------- */
async function refreshDashboard() {
  try {
    const d = await apiGet("/api/dashboard");
    if (!d.ok) return;

    const dev = d.device || {};
    $("header-device-label").textContent = `Thiết bị: ${dev.device_id || "H250521206"} ${dev.device_type ? "• " + dev.device_type : ""} • OpenWrt Local Hub`;

    const rt = d.realtime || {};
    const data = rt.data || {};
    const mqttPill = $("pill-mqtt");
    if (rt.connected && rt.is_fresh) {
      mqttPill.className = "pill ok";
      mqttPill.innerHTML = `<span class="dot"></span> Biến tần: Online`;
    } else if (rt.connected) {
      mqttPill.className = "pill warn";
      mqttPill.innerHTML = `<span class="dot"></span> Đang chờ dữ liệu`;
    } else {
      mqttPill.className = "pill err";
      mqttPill.innerHTML = `<span class="dot"></span> Mất kết nối`;
    }

    $("pill-time").textContent = (d.hub_time || "").slice(11, 19) || "--:--:--";
    $("flow-updated-at").textContent = data.updated_at ? `Cập nhật lúc ${data.updated_at}` : (rt.error || "Đang chờ khung dữ liệu MQTT...");

    // Active Alert Banner
    const activeAlerts = d.alerts_active || [];
    const banner = $("active-alert-banner");
    if (activeAlerts.length > 0) {
      banner.classList.remove("hidden");
      $("alert-banner-title").textContent = activeAlerts[0].title;
      $("alert-banner-msg").textContent = activeAlerts[0].message.split("\n").slice(0, 3).join(" • ");
    } else {
      banner.classList.add("hidden");
    }

    // SVG Flow
    const pvW = Number(data.pv_power_w || 0);
    const loadW = Number(data.load_power_w || 0);
    const gridW = Number(data.grid_power_w || 0);
    const batW = Number(data.battery_power_w || 0);

    $("svg-pv-w").textContent = fmtW(data.pv_power_w ?? 0);
    $("svg-pv-v").textContent = data.pv1_voltage_v != null ? `PV1 ${data.pv1_voltage_v}V` : "Không hỗ trợ";
    $("svg-load-w").textContent = fmtW(data.load_power_w ?? 0);
    $("svg-load-ac").textContent = data.ac_out_voltage_v != null ? `${data.ac_out_voltage_v} V` : "-- V";
    $("svg-grid-w").textContent = `${Math.abs(Math.round(gridW))} W`;
    $("svg-grid-st").textContent = `${data.grid_status || "--"} • ${data.grid_voltage_v ?? "--"}V`;
    $("svg-bat-w").textContent = fmtW(data.battery_power_w ?? 0);
    $("svg-bat-soc").textContent = `${data.battery_soc_pct ?? "--"}% • ${data.battery_voltage_v ?? "--"}V`;
    $("svg-inv-status").textContent = rt.connected ? (data.inverter_status || "Hoạt động") : "Mất kết nối";
    $("svg-inv-temp").textContent = `${data.device_temp_c ?? "--"}°C • ${data.ac_out_freq_hz ?? "--"}Hz`;

    $("line-pv").className.baseVal = `flow-line ${pvW > 5 ? "active-forward" : ""}`;
    $("line-load").className.baseVal = `flow-line ${loadW > 5 ? "active-forward" : ""}`;
    $("line-grid").className.baseVal = `flow-line ${gridW > 5 ? "active-forward" : gridW < -5 ? "active-reverse" : ""}`;
    $("line-bat").className.baseVal = `flow-line ${batW > 5 ? "active-forward" : batW < -5 ? "active-reverse" : ""}`;

    // Bật/tắt hạt năng lượng chuyển động theo công suất thực tế
    $("particles-pv").setAttribute("opacity", pvW > 5 ? "1" : "0");
    $("particles-load").setAttribute("opacity", loadW > 5 ? "1" : "0");
    $("particles-grid").setAttribute("opacity", Math.abs(gridW) > 5 ? "1" : "0");
    $("particles-bat").setAttribute("opacity", Math.abs(batW) > 5 ? "1" : "0");
    if (gridW < -5) {
      $("anim-grid-1").setAttribute("keyPoints", "1;0");
      $("anim-grid-1").setAttribute("keyTimes", "0;1");
      $("anim-grid-2").setAttribute("keyPoints", "1;0");
      $("anim-grid-2").setAttribute("keyTimes", "0;1");
    } else {
      $("anim-grid-1").setAttribute("keyPoints", "0;1");
      $("anim-grid-1").setAttribute("keyTimes", "0;1");
      $("anim-grid-2").setAttribute("keyPoints", "0;1");
      $("anim-grid-2").setAttribute("keyTimes", "0;1");
    }

    // Metric cards
    const td = d.today || {};
    $("m-today-pv").textContent = fmtKwh(td.pv_kwh);
    $("m-rt-pv").textContent = `Công suất PV: ${fmtW(data.pv_power_w ?? 0)}`;
    $("m-today-load").textContent = fmtKwh(td.total_load_kwh);
    $("m-rt-load").textContent = `Công suất tải: ${fmtW(data.load_power_w ?? 0)}`;
    $("m-today-grid").textContent = fmtKwh(td.grid_import_kwh);
    $("m-rt-grid").textContent = `Lưới: ${Math.round(gridW)} W • Phát: ${Number(td.grid_export_kwh || 0).toFixed(2)} kWh`;
    $("m-bat-soc").textContent = data.battery_soc_pct != null ? `${data.battery_soc_pct}%` : "Không hỗ trợ";
    $("m-inv-detail").textContent = `Nhiệt độ: ${data.device_temp_c ?? "--"}°C • AC: ${data.ac_out_voltage_v ?? "--"}V`;

    renderPowerChart("chart-today-power", d.today_series || []);
  } catch (e) {
    // ignore transient poll error
  }
}

/* ---------- Tab 2: Dữ Liệu ---------- */
async function loadDataTab() {
  const range = $("data-range-select").value;
  const res = await apiGet(`/api/history/months?range=${range}`);
  if (!res.ok) return;

  renderMonthsBarChart("chart-months-bar", res.months || []);
  const tbody = $("tbl-months-data");
  tbody.innerHTML = (res.months || [])
    .map(
      (m) => `
      <tr>
        <th>${m.year_month}</th>
        <td class="num">${m.pv_kwh.toFixed(2)}</td>
        <td class="num">${m.solar_used_kwh.toFixed(2)}</td>
        <td class="num">${m.grid_import_kwh.toFixed(2)}</td>
        <td class="num">${m.grid_export_kwh.toFixed(2)}</td>
        <td class="num">${m.total_load_kwh.toFixed(2)}</td>
        <td class="num">${m.bat_charge_kwh.toFixed(2)} / ${m.bat_discharge_kwh.toFixed(2)}</td>
      </tr>
    `
    )
    .join("");

  if (!$("day-picker").value) {
    $("day-picker").value = new Date().toISOString().slice(0, 10);
  }
  loadSelectedDay();
}

async function loadSelectedDay() {
  const dateStr = $("day-picker").value;
  if (!dateStr) return;
  const res = await apiGet(`/api/history/day?date=${dateStr}`);
  if (res.ok) renderPowerChart("chart-selected-day", res.points || []);
}

$("data-range-select").addEventListener("change", loadDataTab);
$("btn-load-day").addEventListener("click", loadSelectedDay);
$("btn-sync-now").addEventListener("click", async () => {
  const res = await apiPost("/api/sync/trigger", {});
  showToast(res.message || "Đã kích hoạt đồng bộ");
  $("pill-sync").textContent = "Đang đồng bộ...";
  setTimeout(loadDataTab, 4000);
});

/* ---------- Tab 3: Tính Toán ---------- */
async function loadCalcTab() {
  const customPrice = Number($("calc-custom-price").value || 2500);
  const res = await apiGet(`/api/analytics/evn?range=12&custom_price=${customPrice}`);
  if (!res.ok) return;

  const t = res.totals || {};
  $("calc-baseline").textContent = fmtVnd(t.baseline_bill_vnd);
  $("calc-evn").textContent = fmtVnd(t.evn_bill_vnd);
  $("calc-savings").textContent = fmtVnd(t.savings_vnd);
  $("calc-savings-custom").textContent = `Đơn giá tùy chỉnh: ${fmtVnd(t.custom_savings_vnd)}`;
  $("calc-lifetime").textContent = fmtVnd(res.lifetime_savings_vnd);

  const months = res.months || [];
  $("tbl-calc-months").innerHTML = months
    .map(
      (m) => `
      <tr>
        <th>${m.year_month}</th>
        <td class="num">${m.pv_kwh.toFixed(2)}</td>
        <td class="num">${m.solar_used_kwh.toFixed(2)}</td>
        <td class="num">${m.grid_import_kwh.toFixed(2)}</td>
        <td class="num">${fmtVnd(m.baseline_bill_vnd)}</td>
        <td class="num">${fmtVnd(m.evn_bill?.total_vnd)}</td>
        <td class="num" style="color:var(--green);font-weight:700;">${fmtVnd(m.savings_vnd)}</td>
      </tr>
    `
    )
    .join("");

  const latest = months[months.length - 1];
  const bd = latest?.evn_bill?.breakdown || [];
  $("tbl-evn-breakdown").innerHTML = bd.length
    ? bd
        .map(
          (b) => `
        <tr>
          <th>${b.tier_name}</th>
          <td class="num">${b.kwh.toFixed(2)}</td>
          <td class="num">${fmtVnd(b.price_vnd)}</td>
          <td class="num">${fmtVnd(b.amount_vnd)}</td>
        </tr>
      `
        )
        .join("")
    : `<tr><td colspan="4" class="sub">Chưa có dữ liệu tiêu thụ điện lưới.</td></tr>`;
}

$("btn-recalc-evn").addEventListener("click", loadCalcTab);

/* ---------- Tab 4: Cài Đặt ---------- */
async function loadSettingsTab() {
  const [sRes, hRes, aRes, syncRes] = await Promise.all([
    apiGet("/api/settings"),
    apiGet("/api/health"),
    apiGet("/api/alerts"),
    apiGet("/api/sync/logs"),
  ]);

  if (sRes.ok) {
    const s = sRes.settings || {};
    $("set-device-id").value = s.device_id || "";
    $("set-system-kw").value = s.system_power_kw ?? 4.0;
    $("set-poll-sec").value = s.poll_interval_sec ?? 5;
    $("set-theme").value = s.theme || "light";

    $("set-ntfy-url").value = s.ntfy_server_url || "https://ntfy.sh";
    $("set-ntfy-topic").value = s.ntfy_topic || "";
    $("set-ntfy-token").value = s.ntfy_token || "";
    $("set-ntfy-prio").value = s.ntfy_priority || "high";
    $("set-pv-thresh").value = s.pv_zero_threshold_w ?? 0;
    $("set-temp-max").value = s.high_temp_threshold_c ?? 75;
    $("set-ntfy-enabled").checked = Boolean(s.ntfy_enabled);
    $("set-pv-alert").checked = Boolean(s.pv_zero_alert_enabled);
    $("set-disc-alert").checked = Boolean(s.disconnect_alert_enabled);
    $("set-vat").value = s.vat_percent ?? 8.0;

    currentTiers = sRes.tiers || [];
    $("evn-tiers-editor").innerHTML = currentTiers
      .map(
        (t, idx) => `
        <div class="field" style="background:var(--surface-2);padding:10px;border-radius:10px;border:1px solid var(--border);">
          <label>${t.tier_name}</label>
          <div style="display:flex;gap:8px;">
            <input type="number" data-tier-limit="${idx}" value="${t.limit_kwh ?? ""}" placeholder="Không giới hạn" />
            <input type="number" data-tier-price="${idx}" value="${t.price_vnd}" placeholder="Đơn giá" />
          </div>
        </div>
      `
      )
      .join("");
  }

  if (hRes.ok) {
    const sys = hRes.system || {};
    const db = hRes.database || {};
    $("hub-health-info").textContent =
      `Uptime: ${hRes.uptime_sec}s • DB: ${db.size_kb ?? 0} KB (${db.counts?.energy_daily ?? 0} ngày, ${db.counts?.energy_history ?? 0} điểm 5p)` +
      (sys.ram_used_mb ? ` • RAM: ${sys.ram_used_mb}/${sys.ram_total_mb} MB` : "");
  }

  const rows = [];
  (aRes.alerts || []).forEach((a) => {
    rows.push({
      ts: a.created_at,
      type: `Cảnh báo (${a.alert_type})`,
      status: a.resolved ? "Đã xử lý" : "Đang mở",
      detail: a.title,
    });
  });
  (syncRes.logs || []).forEach((l) => {
    rows.push({
      ts: l.started_at,
      type: `Đồng bộ (${l.sync_type})`,
      status: l.status,
      detail: `Tải ${l.records_fetched} | Mới ${l.records_inserted} | Cập nhật ${l.records_updated}`,
    });
  });
  rows.sort((a, b) => (b.ts || "").localeCompare(a.ts || ""));
  $("tbl-logs").innerHTML = rows
    .slice(0, 30)
    .map(
      (r) => `
      <tr>
        <td>${r.ts}</td>
        <td>${r.type}</td>
        <td>${r.status}</td>
        <td>${r.detail}</td>
      </tr>
    `
    )
    .join("");
}

$("btn-save-general").addEventListener("click", async () => {
  const theme = $("set-theme").value;
  applyTheme(theme);
  const res = await apiPost("/api/settings", {
    device_id: $("set-device-id").value.trim(),
    system_power_kw: Number($("set-system-kw").value || 4.0),
    poll_interval_sec: Number($("set-poll-sec").value || 5),
    theme,
  });
  showToast(res.ok ? "Đã lưu cấu hình thiết bị" : res.error);
  refreshDashboard();
});

$("btn-save-ntfy").addEventListener("click", async () => {
  const res = await apiPost("/api/settings", {
    ntfy_server_url: $("set-ntfy-url").value.trim(),
    ntfy_topic: $("set-ntfy-topic").value.trim(),
    ntfy_token: $("set-ntfy-token").value.trim(),
    ntfy_priority: $("set-ntfy-prio").value,
    pv_zero_threshold_w: Number($("set-pv-thresh").value || 0),
    high_temp_threshold_c: Number($("set-temp-max").value || 75),
    ntfy_enabled: $("set-ntfy-enabled").checked,
    pv_zero_alert_enabled: $("set-pv-alert").checked,
    disconnect_alert_enabled: $("set-disc-alert").checked,
  });
  showToast(res.ok ? "Đã lưu cấu hình cảnh báo ntfy" : res.error);
});

$("btn-test-ntfy").addEventListener("click", async () => {
  await apiPost("/api/settings", {
    ntfy_server_url: $("set-ntfy-url").value.trim(),
    ntfy_topic: $("set-ntfy-topic").value.trim(),
    ntfy_token: $("set-ntfy-token").value.trim(),
    ntfy_priority: $("set-ntfy-prio").value,
  });
  const res = await apiPost("/api/alerts/test-ntfy", {});
  showToast(res.ok ? res.status : res.error);
});

$("btn-save-evn").addEventListener("click", async () => {
  const updated = currentTiers.map((t, idx) => {
    const limEl = document.querySelector(`[data-tier-limit="${idx}"]`);
    const prEl = document.querySelector(`[data-tier-price="${idx}"]`);
    return {
      tier_index: t.tier_index,
      tier_name: t.tier_name,
      limit_kwh: limEl && limEl.value !== "" ? Number(limEl.value) : null,
      price_vnd: prEl ? Number(prEl.value) : t.price_vnd,
    };
  });
  const res = await apiPost("/api/evn-tariff", {
    vat_percent: Number($("set-vat").value || 8.0),
    tiers: updated,
  });
  showToast(res.ok ? "Đã cập nhật biểu giá EVN" : res.error);
});

$("btn-ack-alert").addEventListener("click", async () => {
  await apiPost("/api/alerts/ack", {});
  refreshDashboard();
});

$("btn-vacuum-db").addEventListener("click", async () => {
  const res = await apiPost("/api/database/vacuum", {});
  showToast(res.ok ? "Đã tối ưu Database" : "Lỗi tối ưu DB");
  loadSettingsTab();
});

$("btn-refresh-logs").addEventListener("click", loadSettingsTab);

/* ---------- Init ---------- */
refreshDashboard();
setInterval(refreshDashboard, 4000);
