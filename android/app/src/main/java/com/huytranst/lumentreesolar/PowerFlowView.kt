package com.huytranst.lumentreesolar

import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.abs

@Composable
fun PowerFlowView(data: RealtimeData, isConnected: Boolean) {
    val pvW = data.pvPowerW ?: 0.0
    val loadW = data.loadPowerW ?: 0.0
    val gridW = data.gridPowerW ?: 0.0
    val batW = data.batteryPowerW ?: 0.0

    val inf = rememberInfiniteTransition(label = "flow")
    val progress by inf.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1800, easing = LinearEasing), RepeatMode.Restart),
        label = "p",
    )
    val dashOffset by inf.animateFloat(
        initialValue = 36f,
        targetValue = 0f,
        animationSpec = infiniteRepeatable(tween(900, easing = LinearEasing), RepeatMode.Restart),
        label = "d",
    )

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(310.dp)
            .clip(RoundedCornerShape(20.dp))
            .background(
                Brush.radialGradient(
                    colors = listOf(Color(0x1A2563EB), MaterialTheme.colorScheme.surfaceVariant.copy(alpha = 0.35f)),
                )
            ),
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val w = size.width
            val h = size.height
            val center = Offset(w / 2f, h / 2f)
            val pvPt = Offset(w * 0.18f, h * 0.18f)
            val loadPt = Offset(w * 0.82f, h * 0.18f)
            val batPt = Offset(w * 0.18f, h * 0.82f)
            val gridPt = Offset(w * 0.82f, h * 0.82f)

            fun drawWire(from: Offset, to: Offset, color: Color, active: Boolean, reverse: Boolean = false) {
                val midX = (from.x + to.x) / 2f
                val path = Path().apply {
                    moveTo(from.x, from.y)
                    cubicTo(midX, from.y, midX, to.y, to.x, to.y)
                }
                drawPath(path, color = Color.Gray.copy(alpha = 0.22f), style = Stroke(width = 8f, cap = StrokeCap.Round))
                if (active) {
                    drawPath(path, color = color.copy(alpha = 0.25f), style = Stroke(width = 22f, cap = StrokeCap.Round))
                    drawPath(
                        path,
                        color = color,
                        style = Stroke(
                            width = 8f,
                            cap = StrokeCap.Round,
                            pathEffect = PathEffect.dashPathEffect(floatArrayOf(18f, 18f), if (reverse) -dashOffset else dashOffset),
                        ),
                    )
                    for (shift in listOf(0f, 0.5f)) {
                        val base = (progress + shift) % 1f
                        val t = if (reverse) 1f - base else base
                        val pt = cubicBezier(from, Offset(midX, from.y), Offset(midX, to.y), to, t)
                        drawCircle(color = color, radius = 12f, center = pt)
                        drawCircle(color = Color.White, radius = 5f, center = pt)
                    }
                }
            }

            drawWire(pvPt, center, Color(0xFFEAB308), pvW > 5)
            drawWire(center, loadPt, Color(0xFF16A34A), loadW > 5)
            drawWire(gridPt, center, Color(0xFFF97316), abs(gridW) > 5, gridW < -5)
            drawWire(center, batPt, Color(0xFF2563EB), abs(batW) > 5, batW < -5)
        }

        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(12.dp),
            verticalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                // 1. Mặt trời + Tấm pin (không khung)
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Canvas(modifier = Modifier.size(64.dp, 36.dp)) {
                        drawCircle(Color(0xFFFACC15), radius = 10.dp.toPx(), center = Offset(12.dp.toPx(), 12.dp.toPx()))
                        val p = Path().apply {
                            moveTo(26.dp.toPx(), 4.dp.toPx())
                            lineTo(62.dp.toPx(), 4.dp.toPx())
                            lineTo(56.dp.toPx(), 32.dp.toPx())
                            lineTo(20.dp.toPx(), 32.dp.toPx())
                            close()
                        }
                        drawPath(p, Color(0xFF1E3A8A))
                        drawPath(p, Color(0xFF38BDF8), style = Stroke(width = 3f))
                    }
                    Text("${pvW.toInt()} W", fontSize = 16.sp, fontWeight = FontWeight.ExtraBold, color = Color(0xFFD97706))
                    Text(data.pv1VoltageV?.let { "PV • ${it.toInt()}V" } ?: "NLMT", fontSize = 10.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }

                // 2. Ngôi nhà (không khung)
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Canvas(modifier = Modifier.size(48.dp, 36.dp)) {
                        val roof = Path().apply {
                            moveTo(size.width / 2, 2f)
                            lineTo(size.width - 2f, 16.dp.toPx())
                            lineTo(2f, 16.dp.toPx())
                            close()
                        }
                        drawPath(roof, Color(0xFF2563EB))
                        drawRoundRect(
                            color = Color.White,
                            topLeft = Offset(8.dp.toPx(), 16.dp.toPx()),
                            size = Size(32.dp.toPx(), 18.dp.toPx()),
                            cornerRadius = CornerRadius(4f, 4f),
                        )
                        drawRect(Color(0xFFFDE047), topLeft = Offset(13.dp.toPx(), 20.dp.toPx()), size = Size(8.dp.toPx(), 8.dp.toPx()))
                        drawRect(Color(0xFF2563EB), topLeft = Offset(26.dp.toPx(), 20.dp.toPx()), size = Size(8.dp.toPx(), 14.dp.toPx()))
                    }
                    Text("${loadW.toInt()} W", fontSize = 16.sp, fontWeight = FontWeight.ExtraBold, color = Color(0xFF16A34A))
                    Text(data.acOutVoltageV?.let { "Tải • ${it.toInt()}V" } ?: "Tải nhà", fontSize = 10.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }

            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                // 3. Pin lưu trữ (không khung)
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Canvas(modifier = Modifier.size(32.dp, 34.dp)) {
                        drawRoundRect(Color(0xFF2563EB), topLeft = Offset(4.dp.toPx(), 4.dp.toPx()), size = Size(24.dp.toPx(), 28.dp.toPx()), cornerRadius = CornerRadius(8f, 8f), style = Stroke(width = 5f))
                        val pct = ((data.batterySocPct ?: 0.0) / 100.0).coerceIn(0.0, 1.0).toFloat()
                        val hFill = maxOf(6f, 20.dp.toPx() * pct)
                        drawRect(Color(0xFF2563EB), topLeft = Offset(8.dp.toPx(), 28.dp.toPx() - hFill), size = Size(16.dp.toPx(), hFill))
                    }
                    Text("${batW.toInt()} W", fontSize = 15.sp, fontWeight = FontWeight.ExtraBold, color = Color(0xFF2563EB))
                    Text("Pin • ${data.batterySocPct?.toInt() ?: 0}%", fontSize = 10.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }

                // 4. Trụ điện EVN (không khung)
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Canvas(modifier = Modifier.size(40.dp, 34.dp)) {
                        val cx = size.width / 2f
                        drawLine(Color(0xFFF97316), Offset(cx, 2f), Offset(cx - 12.dp.toPx(), size.height - 2f), strokeWidth = 5f)
                        drawLine(Color(0xFFF97316), Offset(cx, 2f), Offset(cx + 12.dp.toPx(), size.height - 2f), strokeWidth = 5f)
                        drawLine(Color(0xFFF97316), Offset(4.dp.toPx(), 10.dp.toPx()), Offset(size.width - 4.dp.toPx(), 10.dp.toPx()), strokeWidth = 5f)
                        drawLine(Color(0xFFF97316), Offset(6.dp.toPx(), 20.dp.toPx()), Offset(size.width - 6.dp.toPx(), 20.dp.toPx()), strokeWidth = 5f)
                    }
                    Text("${abs(gridW).toInt()} W", fontSize = 15.sp, fontWeight = FontWeight.ExtraBold, color = Color(0xFFF97316))
                    Text(data.gridStatus ?: "EVN", fontSize = 10.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }

        // Biến tần trung tâm
        Column(
            modifier = Modifier
                .align(Alignment.Center)
                .clip(RoundedCornerShape(16.dp))
                .background(MaterialTheme.colorScheme.surface)
                .border(2.dp, Color(0xFF2563EB), RoundedCornerShape(16.dp))
                .padding(8.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Column(
                modifier = Modifier
                    .width(84.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(Color(0xFF0F172A))
                    .padding(vertical = 6.dp, horizontal = 6.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text("LUMENTREE", fontSize = 9.sp, fontWeight = FontWeight.Black, color = Color(0xFF38BDF8))
                Text(if (isConnected) "ONLINE" else "OFFLINE", fontSize = 10.sp, fontWeight = FontWeight.Bold, color = if (isConnected) Color(0xFF34D399) else Color(0xFFF87171))
                Text("${data.deviceTempC?.let { "%.1f°C".format(it) } ?: "--"} • ${data.acOutFreqHz?.toInt() ?: 0}Hz", fontSize = 8.sp, color = Color(0xFF94A3B8))
            }
            Spacer(modifier = Modifier.height(5.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(6.dp).clip(CircleShape).background(if (isConnected) Color(0xFF10B981) else Color.Red))
                Box(Modifier.size(6.dp).clip(CircleShape).background(Color(0xFF3B82F6)))
                Box(Modifier.size(6.dp).clip(CircleShape).background(if (pvW > 5) Color(0xFFFACC15) else Color.Gray))
            }
        }
    }
}

private fun cubicBezier(p0: Offset, p1: Offset, p2: Offset, p3: Offset, t: Float): Offset {
    val u = 1f - t
    val tt = t * t
    val uu = u * u
    val uuu = uu * u
    val ttt = tt * t
    return Offset(
        x = uuu * p0.x + 3f * uu * t * p1.x + 3f * u * tt * p2.x + ttt * p3.x,
        y = uuu * p0.y + 3f * uu * t * p1.y + 3f * u * tt * p2.y + ttt * p3.y,
    )
}
