package com.huytranst.lumentreesolar

import android.app.Application
import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone

class SolarStore(app: Application) : AndroidViewModel(app) {
    private val prefs = app.getSharedPreferences("lumentree_store", Context.MODE_PRIVATE)

    var settings by mutableStateOf(AppSettings())
    var tiers by mutableStateOf(EvnCalculator.defaultTiers)
    var deviceType by mutableStateOf("")
    var realtime by mutableStateOf(RealtimeData())
    var mqttConnected by mutableStateOf(false)
    var mqttError by mutableStateOf<String?>(null)
    var dailyMap by mutableStateOf<Map<String, DailyEnergy>>(emptyMap())
    var todaySeries by mutableStateOf<List<PowerPoint>>(emptyList())
    var isSyncing by mutableStateOf(false)
    var syncStatusText by mutableStateOf("")
    var lastSyncAt by mutableStateOf("")
    var toastMessage by mutableStateOf<String?>(null)

    private var token: String = ""
    private var deviceSN: String = ""

    private val mqtt = LumentreeMqtt { connected, data, err ->
        viewModelScope.launch(Dispatchers.Main) {
            mqttConnected = connected
            mqttError = err
            if (data != null) realtime = data
        }
    }

    val needsDeviceSetup: Boolean
        get() = settings.deviceID.trim().isEmpty()

    init {
        loadFromPrefs()
        if (!needsDeviceSetup) {
            start()
        }
    }

    fun todayString(): String {
        val fmt = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply {
            timeZone = TimeZone.getTimeZone("Asia/Ho_Chi_Minh")
        }
        return fmt.format(Date())
    }

    val todayEnergy: DailyEnergy
        get() = dailyMap[todayString()] ?: DailyEnergy(date = todayString())

    fun monthlyEconomics(range: Int = 3): List<MonthlyEconomics> {
        val list = EvnCalculator.buildMonthlyEconomics(
            daily = dailyMap.values.sortedBy { it.date },
            tiers = tiers,
            vatPercent = settings.vatPercent,
            customPrice = settings.customUnitPriceVnd,
        )
        return if (list.size > range) list.takeLast(range) else list
    }

    fun saveDeviceIDAndConnect(newID: String) {
        val clean = newID.trim().uppercase(Locale.US)
        if (clean.isEmpty()) {
            showToast("Vui lòng nhập Device ID")
            return
        }
        if (clean != settings.deviceID) {
            dailyMap = emptyMap()
            todaySeries = emptyList()
            token = ""
            deviceSN = clean
            realtime = RealtimeData()
        }
        settings = settings.copy(deviceID = clean)
        saveToPrefs()
        start()
        showToast("Đã lưu Device ID: $clean")
    }

    fun updateSettings(newSettings: AppSettings, reconnect: Boolean = false) {
        settings = newSettings
        saveToPrefs()
        if (reconnect && !needsDeviceSetup) start()
        showToast("Đã lưu cấu hình")
    }

    fun start() {
        if (needsDeviceSetup) return
        viewModelScope.launch {
            connectAndSync(forceAll = false)
        }
    }

    fun onAppForeground() {
        if (needsDeviceSetup) return
        val sn = deviceSN.ifEmpty { settings.deviceID.trim() }
        mqtt.start(sn, settings.pollIntervalSec)
        viewModelScope.launch {
            val tStr = todayString()
            runCatching {
                val res = withContext(Dispatchers.IO) { LumentreeApi.fetchDayDetail(sn, token, tStr) }
                dailyMap = dailyMap + (tStr to res.first)
                if (res.second.isNotEmpty()) todaySeries = res.second
                saveToPrefs()
            }
        }
    }

    fun onAppBackground() {
        mqtt.stop()
        mqttConnected = false
    }

    private suspend fun connectAndSync(forceAll: Boolean) {
        val devID = settings.deviceID.trim()
        if (devID.isEmpty()) return
        try {
            val auth = withContext(Dispatchers.IO) { LumentreeApi.authenticate(devID) }
            token = auth.token
            deviceSN = auth.deviceSN
            deviceType = auth.deviceType
            mqtt.start(deviceSN, settings.pollIntervalSec)
            syncLast3Months(forceAll)
        } catch (e: Exception) {
            mqttError = e.message
            mqtt.start(devID, settings.pollIntervalSec)
        }
    }

    fun triggerSync(forceAll: Boolean = true) {
        viewModelScope.launch { syncLast3Months(forceAll) }
    }

    private suspend fun syncLast3Months(forceAll: Boolean) {
        if (isSyncing || needsDeviceSetup) return
        isSyncing = true
        syncStatusText = "Đang xác thực Lumentree..."
        try {
            if (token.isEmpty()) {
                val auth = withContext(Dispatchers.IO) { LumentreeApi.authenticate(settings.deviceID) }
                token = auth.token
                deviceSN = auth.deviceSN
                deviceType = auth.deviceType
            }

            val tz = TimeZone.getTimeZone("Asia/Ho_Chi_Minh")
            val cal = Calendar.getInstance(tz)
            val df = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { timeZone = tz }
            val now = Date()
            val tStr = todayString()

            val dates = mutableListOf<String>()
            for (offset in 0 until 3) {
                val c = cal.clone() as Calendar
                c.add(Calendar.MONTH, -offset)
                val maxDay = if (offset == 0) cal.get(Calendar.DAY_OF_MONTH) else c.getActualMaximum(Calendar.DAY_OF_MONTH)
                for (d in 1..maxDay) {
                    c.set(Calendar.DAY_OF_MONTH, d)
                    val dStr = df.format(c.time)
                    val isRecent = kotlin.math.abs(now.time - c.time.time) <= 48L * 3600_000L
                    if (forceAll || dStr == tStr || isRecent || !dailyMap.containsKey(dStr)) {
                        dates.add(dStr)
                    }
                }
            }

            val total = dates.size
            var done = 0
            var success = 0
            var lastErr: String? = null
            syncStatusText = "Đang tải 0/$total ngày..."

            val sem = Semaphore(4)
            val newMap = dailyMap.toMutableMap()
            val jobs = dates.map { dStr ->
                viewModelScope.async(Dispatchers.IO) {
                    sem.withPermit {
                        var res: Pair<DailyEnergy, List<PowerPoint>>? = null
                        var err: String? = null
                        for (attempt in 0..1) {
                            try {
                                res = LumentreeApi.fetchDayDetail(deviceSN, token, dStr)
                                err = null
                                break
                            } catch (e: Exception) {
                                err = e.message
                            }
                        }
                        Triple(dStr, res, err)
                    }
                }
            }

            val results = jobs.awaitAll()
            for ((dStr, res, err) in results) {
                done++
                if (res != null) {
                    newMap[dStr] = res.first
                    if (dStr == tStr && res.second.isNotEmpty()) {
                        todaySeries = res.second
                    }
                    success++
                } else if (err != null) {
                    lastErr = err
                }
            }
            dailyMap = newMap
            val tsFmt = SimpleDateFormat("HH:mm dd/MM/yyyy", Locale.US).apply { timeZone = tz }
            lastSyncAt = tsFmt.format(Date())
            saveToPrefs()

            syncStatusText = if (total > 0 && success == 0) {
                "Lỗi đồng bộ: ${lastErr ?: "Không nhận được dữ liệu"}"
            } else {
                "Đã đồng bộ $success/$total ngày lúc $lastSyncAt"
            }
            showToast(syncStatusText)
        } catch (e: Exception) {
            syncStatusText = "Lỗi xác thực: ${e.message}"
            showToast(syncStatusText)
        } finally {
            isSyncing = false
        }
    }

    fun testNtfy() {
        val srv = settings.ntfyServerURL.trim().trimEnd('/')
        val topic = settings.ntfyTopic.trim().trimStart('/')
        if (srv.isEmpty() || topic.isEmpty()) {
            showToast("Vui lòng nhập Server URL và Topic ntfy")
            return
        }
        viewModelScope.launch(Dispatchers.IO) {
            try {
                val conn = (URL("$srv/$topic").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    doOutput = true
                    setRequestProperty("Title", "Lumentree Solar Pro - Test")
                    setRequestProperty("Priority", "high")
                    if (settings.ntfyToken.isNotEmpty()) {
                        setRequestProperty("Authorization", "Bearer ${settings.ntfyToken}")
                    }
                    OutputStreamWriter(outputStream, Charsets.UTF_8).use {
                        it.write("KIỂM TRA KẾT NỐI NTFY\nThiết bị: ${settings.deviceID}")
                    }
                }
                val code = conn.responseCode
                withContext(Dispatchers.Main) {
                    showToast(if (code in 200..299) "Đã gửi thông báo thử nghiệm ntfy!" else "ntfy trả về HTTP $code")
                }
            } catch (e: Exception) {
                withContext(Dispatchers.Main) { showToast("Lỗi gửi ntfy: ${e.message}") }
            }
        }
    }

    fun showToast(msg: String) {
        toastMessage = msg
        viewModelScope.launch {
            delay(2800)
            if (toastMessage == msg) toastMessage = null
        }
    }

    private fun saveToPrefs() {
        val root = JSONObject().apply {
            put("deviceID", settings.deviceID)
            put("systemPowerKw", settings.systemPowerKw)
            put("pollIntervalSec", settings.pollIntervalSec)
            put("vatPercent", settings.vatPercent)
            put("customUnitPriceVnd", settings.customUnitPriceVnd)
            put("ntfyEnabled", settings.ntfyEnabled)
            put("ntfyServerURL", settings.ntfyServerURL)
            put("ntfyTopic", settings.ntfyTopic)
            put("ntfyToken", settings.ntfyToken)
            put("themeMode", settings.themeMode)
            put("lastSyncAt", lastSyncAt)

            val arr = JSONArray()
            dailyMap.values.forEach { d ->
                arr.put(
                    JSONObject().apply {
                        put("date", d.date)
                        put("pvKwh", d.pvKwh)
                        put("gridImportKwh", d.gridImportKwh)
                        put("gridExportKwh", d.gridExportKwh)
                        put("homeloadKwh", d.homeloadKwh)
                        put("essentialKwh", d.essentialKwh)
                        put("totalLoadKwh", d.totalLoadKwh)
                        put("solarUsedKwh", d.solarUsedKwh)
                        put("batChargeKwh", d.batChargeKwh)
                        put("batDischargeKwh", d.batDischargeKwh)
                    }
                )
            }
            put("daily", arr)
        }
        prefs.edit().putString("store_json", root.toString()).apply()
    }

    private fun loadFromPrefs() {
        val raw = prefs.getString("store_json", null) ?: return
        runCatching {
            val root = JSONObject(raw)
            settings = AppSettings(
                deviceID = root.optString("deviceID", ""),
                systemPowerKw = root.optDouble("systemPowerKw", 4.0),
                pollIntervalSec = root.optInt("pollIntervalSec", 5),
                vatPercent = root.optDouble("vatPercent", 8.0),
                customUnitPriceVnd = root.optDouble("customUnitPriceVnd", 2500.0),
                ntfyEnabled = root.optBoolean("ntfyEnabled", false),
                ntfyServerURL = root.optString("ntfyServerURL", "https://ntfy.sh"),
                ntfyTopic = root.optString("ntfyTopic", ""),
                ntfyToken = root.optString("ntfyToken", ""),
                themeMode = root.optString("themeMode", "light"),
            )
            lastSyncAt = root.optString("lastSyncAt", "")
            val arr = root.optJSONArray("daily") ?: JSONArray()
            val map = mutableMapOf<String, DailyEnergy>()
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                val d = DailyEnergy(
                    date = o.getString("date"),
                    pvKwh = o.optDouble("pvKwh", 0.0),
                    gridImportKwh = o.optDouble("gridImportKwh", 0.0),
                    gridExportKwh = o.optDouble("gridExportKwh", 0.0),
                    homeloadKwh = o.optDouble("homeloadKwh", 0.0),
                    essentialKwh = o.optDouble("essentialKwh", 0.0),
                    totalLoadKwh = o.optDouble("totalLoadKwh", 0.0),
                    solarUsedKwh = o.optDouble("solarUsedKwh", 0.0),
                    batChargeKwh = o.optDouble("batChargeKwh", 0.0),
                    batDischargeKwh = o.optDouble("batDischargeKwh", 0.0),
                )
                map[d.date] = d
            }
            dailyMap = map
        }
    }

    override fun onCleared() {
        mqtt.stop()
        super.onCleared()
    }
}
