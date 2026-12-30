package com.huytranst.lumentreesolar

import org.json.JSONObject
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.math.max

object LumentreeApi {
    private const val BASE_URL = "http://lesvr.suntcn.com"
    private const val UA = "Mozilla/5.0 (Linux; Android 10; SM-G970F) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/91.0.4472.120 Mobile Safari/537.36"

    private fun request(
        endpoint: String,
        method: String = "GET",
        token: String? = null,
        formBody: String? = null,
    ): JSONObject {
        val conn = (URL("$BASE_URL$endpoint").openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 15000
            readTimeout = 20000
            setRequestProperty("versionCode", "1.6.3")
            setRequestProperty("platform", "2")
            setRequestProperty("wifiStatus", "1")
            setRequestProperty("User-Agent", UA)
            setRequestProperty("Accept", "application/json, text/plain, */*")
            if (!token.isNullOrEmpty()) {
                setRequestProperty("Authorization", token)
            }
            if (formBody != null) {
                doOutput = true
                setRequestProperty("Content-Type", "application/x-www-form-urlencoded")
                setRequestProperty("source", "2")
                OutputStreamWriter(outputStream, Charsets.UTF_8).use { it.write(formBody) }
            }
        }
        val text = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
        return JSONObject(text)
    }

    data class AuthResult(val token: String, val deviceSN: String, val deviceType: String)

    fun authenticate(deviceId: String): AuthResult {
        val cleanId = deviceId.trim()
        val timeJson = request("/lesvr/getServerTime")
        val serverTime = timeJson.optJSONObject("data")?.optLong("serverTime", 0L) ?: 0L
        if (serverTime == 0L) error("Không lấy được serverTime")

        val form = "deviceIds=${URLEncoder.encode(cleanId, "UTF-8")}&serverTime=$serverTime"
        val shareJson = request("/lesvr/shareDevices", method = "POST", formBody = form)
        val token = shareJson.optJSONObject("data")?.optString("token", "") ?: ""
        if (token.isEmpty()) error("Không lấy được token cho $cleanId")

        var sn = cleanId
        var dType = ""
        runCatching {
            val devJson = request("/lesvr/deviceManage?page=1&snName=${URLEncoder.encode(cleanId, "UTF-8")}", method = "POST", token = token)
            val first = devJson.optJSONObject("data")?.optJSONArray("devices")?.optJSONObject(0)
            if (first != null) {
                sn = first.optString("deviceId", cleanId).ifEmpty { cleanId }
                dType = first.optString("deviceType", "")
            }
        }
        return AuthResult(token, sn, dType)
    }

    fun fetchDayDetail(deviceSN: String, token: String, dateStr: String): Pair<DailyEnergy, List<PowerPoint>> {
        val json = request("/lesvr/getAllDayData?deviceId=${URLEncoder.encode(deviceSN, "UTF-8")}&queryDate=$dateStr", token = token)
        if (json.optInt("returnValue", 0) != 1) {
            error(json.optString("msg", "Lỗi API ngày $dateStr"))
        }
        val titleParams = json.optJSONObject("data")?.optJSONArray("titleParams")
            ?: error("Không có titleParams ngày $dateStr")

        var pv = 0.0
        var gridIn = 0.0
        var home = 0.0
        var ess = 0.0
        var batC = 0.0
        var batD = 0.0
        val series = mutableMapOf<String, List<Double>>()
        var maxLen = 0

        for (i in 0 until titleParams.length()) {
            val item = titleParams.optJSONObject(i) ?: continue
            val key = item.optString("tableKey", "")
            val valKwh = Math.round((item.optDouble("tableValue", 0.0) / 10.0) * 1000.0) / 1000.0
            when (key) {
                "pv" -> pv = valKwh
                "grid" -> gridIn = valKwh
                "homeload" -> home = valKwh
                "essentialLoad" -> ess = valKwh
                "bat" -> batC = valKwh
                "batF" -> batD = valKwh
            }
            val arr = item.optJSONArray("tableValueInfo")
            if (arr != null && key.isNotEmpty()) {
                val list = List(arr.length()) { idx -> arr.optDouble(idx, 0.0) }
                series[key] = list
                if (list.size > maxLen) maxLen = list.size
            }
        }

        val gridSeries = series["grid"].orEmpty()
        val gridExport = Math.round(gridSeries.filter { it < 0 }.sumOf { (-it) * (5.0 / 60.0) / 1000.0 } * 1000.0) / 1000.0
        val totalLoad = Math.round((home + ess) * 1000.0) / 1000.0
        val solarUsed = Math.round(max(0.0, totalLoad - gridIn - batD) * 1000.0) / 1000.0

        val points = mutableListOf<PowerPoint>()
        if (maxLen > 0) {
            val tz = TimeZone.getTimeZone("Asia/Ho_Chi_Minh")
            val df = SimpleDateFormat("yyyy-MM-dd", Locale.US).apply { timeZone = tz }
            val tsFmt = SimpleDateFormat("yyyy-MM-dd HH:mm:00", Locale.US).apply { timeZone = tz }
            val baseMs = df.parse(dateStr)?.time ?: Date().time
            val pvArr = series["pv"].orEmpty()
            val loadArr = series["homeload"].orEmpty()
            for (i in 0 until minOf(maxLen, 288)) {
                val ts = tsFmt.format(Date(baseMs + i * 5L * 60_000L))
                points.add(
                    PowerPoint(
                        timestamp = ts,
                        pvW = pvArr.getOrElse(i) { 0.0 },
                        gridW = gridSeries.getOrElse(i) { 0.0 },
                        loadW = loadArr.getOrElse(i) { 0.0 },
                    )
                )
            }
        }

        return DailyEnergy(
            date = dateStr,
            pvKwh = pv,
            gridImportKwh = gridIn,
            gridExportKwh = gridExport,
            homeloadKwh = home,
            essentialKwh = ess,
            totalLoadKwh = totalLoad,
            solarUsedKwh = solarUsed,
            batChargeKwh = batC,
            batDischargeKwh = batD,
        ) to points
    }
}
