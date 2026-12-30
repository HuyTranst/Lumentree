package com.huytranst.lumentreesolar

import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import kotlin.concurrent.thread

class LumentreeMqtt(
    private val onSnapshot: (connected: Boolean, data: RealtimeData?, error: String?) -> Unit,
) {
    private val user = byteArrayOf(0x3B, 0x2A, 0x2A, 0x2F, 0x29, 0x3F, 0x28).map { (it.toInt() xor 0x5A).toByte() }.toByteArray().toString(Charsets.US_ASCII)
    private val pass = byteArrayOf(0x3B, 0x2A, 0x2A, 0x6C, 0x6C, 0x6C).map { (it.toInt() xor 0x5A).toByte() }.toByteArray().toString(Charsets.US_ASCII)

    @Volatile private var stopped = false
    @Volatile private var socket: Socket? = null
    private var worker: Thread? = null

    fun start(deviceSN: String, intervalSec: Int) {
        stop()
        if (deviceSN.isBlank()) return
        stopped = false
        val delayMs = maxOf(3, intervalSec) * 1000L
        worker = thread(isDaemon = true, name = "lumentree-mqtt") {
            while (!stopped) {
                try {
                    runSession(deviceSN, delayMs)
                } catch (e: Exception) {
                    if (!stopped) onSnapshot(false, null, "Mất kết nối MQTT, đang thử lại...")
                }
                if (!stopped) Thread.sleep(4000)
            }
        }
    }

    fun stop() {
        stopped = true
        runCatching { socket?.close() }
        socket = null
    }

    private fun encStr(s: String): ByteArray {
        val b = s.toByteArray(Charsets.UTF_8)
        return ByteBuffer.allocate(2 + b.size).putShort(b.size.toShort()).put(b).array()
    }

    private fun encLen(len: Int): ByteArray {
        var n = len
        val out = ByteArrayOutputStream()
        do {
            var d = n % 128
            n /= 128
            if (n > 0) d = d or 0x80
            out.write(d)
        } while (n > 0)
        return out.toByteArray()
    }

    private fun crc16(data: ByteArray): Int {
        var crc = 0xFFFF
        for (byte in data) {
            crc = crc xor (byte.toInt() and 0xFF)
            repeat(8) {
                crc = if ((crc and 1) != 0) (crc ushr 1) xor 0xA001 else (crc ushr 1)
            }
        }
        return crc
    }

    private fun buildModbusFrame(): ByteArray {
        val adu = byteArrayOf(1, 3, 0, 0, 0, 151.toByte())
        val crc = crc16(adu)
        return adu + byteArrayOf((crc and 0xFF).toByte(), ((crc ushr 8) and 0xFF).toByte())
    }

    private fun runSession(sn: String, delayMs: Long) {
        val sock = Socket()
        socket = sock
        sock.connect(InetSocketAddress("lesvr.suntcn.com", 1886), 10000)
        sock.soTimeout = 45000

        val out = sock.getOutputStream()
        val inp = DataInputStream(sock.getInputStream())

        // CONNECT
        val vh = ByteArrayOutputStream().apply {
            write(encStr("MQTT"))
            write(4)
            write(0xC2)
            write(byteArrayOf(0, 20))
            write(encStr("android-lumentree-$sn-${System.currentTimeMillis() / 1000}"))
            write(encStr(user))
            write(encStr(pass))
        }.toByteArray()
        out.write(byteArrayOf(0x10) + encLen(vh.size) + vh)
        out.flush()

        val ack = ByteArray(4)
        inp.readFully(ack)
        if (ack[0].toInt() != 0x20 || ack[3].toInt() != 0) error("CONNACK error")

        // SUBSCRIBE
        val sub = ByteArrayOutputStream().apply {
            write(byteArrayOf(0, 1))
            write(encStr("reportApp/$sn"))
            write(0)
        }.toByteArray()
        out.write(byteArrayOf(0x82.toByte()) + encLen(sub.size) + sub)
        out.flush()

        onSnapshot(true, null, null)

        val pubPayload = ByteArrayOutputStream().apply {
            write(encStr("listenApp/$sn"))
            write(buildModbusFrame())
        }.toByteArray()
        val pubPkt = byteArrayOf(0x30) + encLen(pubPayload.size) + pubPayload

        val poller = thread(isDaemon = true) {
            try {
                while (!stopped && !sock.isClosed) {
                    synchronized(out) {
                        out.write(pubPkt)
                        out.flush()
                    }
                    Thread.sleep(delayMs)
                }
            } catch (_: Exception) {
            }
        }

        try {
            while (!stopped) {
                val hdr = inp.readUnsignedByte()
                var remLen = 0
                var mult = 1
                while (true) {
                    val b = inp.readUnsignedByte()
                    remLen += (b and 0x7F) * mult
                    mult *= 128
                    if ((b and 0x80) == 0) break
                }
                val payload = ByteArray(remLen)
                if (remLen > 0) inp.readFully(payload)
                if ((hdr ushr 4) == 3 && payload.size > 2) {
                    val tLen = ((payload[0].toInt() and 0xFF) shl 8) or (payload[1].toInt() and 0xFF)
                    if (2 + tLen < payload.size) {
                        val msg = payload.copyOfRange(2 + tLen, payload.size)
                        val hexStr = msg.joinToString("") { "%02x".format(it) }
                        parseModbusHex(hexStr)?.let { onSnapshot(true, it, null) }
                    }
                }
            }
        } finally {
            poller.interrupt()
            runCatching { sock.close() }
        }
    }

    private fun readReg(db: ByteArray, idx: Int, signed: Boolean = false, factor: Double = 1.0): Double? {
        val off = idx * 2
        if (off + 2 > db.size) return null
        val bb = ByteBuffer.wrap(db, off, 2).order(ByteOrder.BIG_ENDIAN)
        val raw = if (signed) bb.short.toDouble() else (bb.short.toInt() and 0xFFFF).toDouble()
        return Math.round(raw * factor * 100.0) / 100.0
    }

    private fun parseModbusHex(payloadHex: String): RealtimeData? {
        val sep = "2b2b2b2b"
        val respHex = when {
            payloadHex.contains(sep) -> payloadHex.substringAfter(sep).takeIf { it.startsWith("0103") }
            payloadHex.startsWith("0103") -> payloadHex
            else -> null
        } ?: return null
        if (respHex.length < 12) return null

        val frame = ByteArray(respHex.length / 2) { i ->
            respHex.substring(i * 2, i * 2 + 2).toInt(16).toByte()
        }
        if (frame.size < 6) return null
        val expCrc = (frame[frame.size - 2].toInt() and 0xFF) or ((frame[frame.size - 1].toInt() and 0xFF) shl 8)
        if (crc16(frame.copyOfRange(0, frame.size - 2)) != expCrc) return null

        val db = frame.copyOfRange(3, frame.size - 2)
        if (db.size !in listOf(190, 198, 202, 302)) return null

        val pv1 = readReg(db, 22)
        val pv2 = readReg(db, 74)
        val pvTotal = if (pv1 != null || pv2 != null) (pv1 ?: 0.0) + (pv2 ?: 0.0) else null
        val batP = readReg(db, 61, signed = true)?.let { -it }
        val gridW = readReg(db, 59, signed = true)
        val gridSt = when {
            (gridW ?: 0.0) > 0 -> "Đang mua EVN"
            (gridW ?: 0.0) < 0 -> "Đang phát lưới"
            else -> "Không tải"
        }
        val tempC = readReg(db, 24, signed = true)?.let {
            val t = Math.round(((it - 1000.0) / 10.0) * 10.0) / 10.0
            if (t > -40 && t < 150) t else null
        }
        val fmt = SimpleDateFormat("HH:mm:ss", Locale.US).apply { timeZone = TimeZone.getTimeZone("Asia/Ho_Chi_Minh") }

        return RealtimeData(
            pvPowerW = pvTotal,
            pv1VoltageV = readReg(db, 20),
            batterySocPct = readReg(db, 50),
            batteryPowerW = batP,
            batteryVoltageV = readReg(db, 11, factor = 0.01),
            gridPowerW = gridW,
            gridStatus = gridSt,
            gridVoltageV = readReg(db, 15, factor = 0.1),
            loadPowerW = readReg(db, 67, signed = true),
            acOutVoltageV = readReg(db, 13, factor = 0.1),
            acOutFreqHz = readReg(db, 16, factor = 0.01),
            deviceTempC = tempC,
            updatedAt = fmt.format(Date()),
        )
    }
}
