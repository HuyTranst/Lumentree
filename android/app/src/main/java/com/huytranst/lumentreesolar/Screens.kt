package com.huytranst.lumentreesolar

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import java.text.NumberFormat
import java.util.Locale

enum class NavTab(val label: String, val icon: ImageVector) {
    HOME("Trang Chủ", Icons.Default.Home),
    DATA("Dữ Liệu", Icons.Default.BarChart),
    CALC("Tính Toán", Icons.Default.Calculate),
    SETTINGS("Cài Đặt", Icons.Default.Settings),
}

fun formatVnd(amount: Long): String {
    val nf = NumberFormat.getInstance(Locale("vi", "VN"))
    return "${nf.format(amount)} đ"
}

@Composable
fun DeviceSetupDialog(store: SolarStore) {
    var inputId by remember { mutableStateOf("") }
    val focus = LocalFocusManager.current

    AlertDialog(
        onDismissRequest = {},
        title = { Text("Cấu hình thiết bị Lumentree", fontWeight = FontWeight.Bold) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text("Máy mới cài đặt lần đầu. Vui lòng nhập Device ID biến tần Lumentree để bắt đầu giám sát và đồng bộ.")
                OutlinedTextField(
                    value = inputId,
                    onValueChange = { inputId = it },
                    label = { Text("Device ID") },
                    placeholder = { Text("Ví dụ: H250521206") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        },
        confirmButton = {
            Button(
                onClick = {
                    focus.clearFocus()
                    store.saveDeviceIDAndConnect(inputId)
                },
                enabled = inputId.trim().isNotEmpty(),
            ) {
                Text("Lưu & Kết nối")
            }
        },
    )
}

@Composable
fun HomeScreen(store: SolarStore) {
    val td = store.todayEnergy
    val rt = store.realtime

    LazyColumn(
        modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp),
        contentPadding = PaddingValues(top = 12.dp, bottom = 104.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column {
                    Text("Solar Energy Pro", fontSize = 22.sp, fontWeight = FontWeight.Bold)
                    Text("${store.settings.deviceID} ${if (store.deviceType.isNotEmpty()) "• ${store.deviceType}" else ""}", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                AssistChip(
                    onClick = {},
                    label = { Text(if (store.mqttConnected) "Online" else "Đang kết nối", fontWeight = FontWeight.Bold) },
                )
            }
        }

        item {
            Card(shape = RoundedCornerShape(20.dp)) {
                Column(Modifier.padding(12.dp)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Sơ đồ dòng điện thời gian thực", fontWeight = FontWeight.Bold)
                        Text(rt.updatedAt ?: "--:--:--", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    Spacer(Modifier.height(8.dp))
                    PowerFlowView(data = rt, isConnected = store.mqttConnected)
                }
            }
        }

        item {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                MetricTile("Sản lượng PV", "%.2f kWh".format(td.pvKwh), "PV: ${rt.pvPowerW?.toInt() ?: 0} W", Color(0xFFD97706), Modifier.weight(1f))
                MetricTile("Tiêu thụ hôm nay", "%.2f kWh".format(td.totalLoadKwh), "Tải: ${rt.loadPowerW?.toInt() ?: 0} W", Color(0xFF16A34A), Modifier.weight(1f))
            }
        }

        item {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                MetricTile("Mua từ EVN", "%.2f kWh".format(td.gridImportKwh), "Phát: %.2f kWh".format(td.gridExportKwh), Color(0xFFDC2626), Modifier.weight(1f))
                MetricTile("Biến tần & Pin", "${rt.batterySocPct?.toInt() ?: 0}%", "Nhiệt: ${rt.deviceTempC?.let { "%.1f°C".format(it) } ?: "--"}", Color(0xFF2563EB), Modifier.weight(1f))
            }
        }
    }
}

@Composable
private fun MetricTile(title: String, value: String, sub: String, color: Color, modifier: Modifier) {
    Card(modifier = modifier, shape = RoundedCornerShape(16.dp)) {
        Column(Modifier.padding(14.dp)) {
            Text(title, fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant, fontWeight = FontWeight.SemiBold)
            Spacer(Modifier.height(4.dp))
            Text(value, fontSize = 20.sp, fontWeight = FontWeight.ExtraBold, color = color)
            Text(sub, fontSize = 11.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

@Composable
fun DataScreen(store: SolarStore) {
    var range by remember { mutableIntStateOf(3) }
    val months = store.monthlyEconomics(range)

    LazyColumn(
        modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp),
        contentPadding = PaddingValues(top = 12.dp, bottom = 104.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Text("Dữ Liệu Lịch Sử", fontSize = 22.sp, fontWeight = FontWeight.Bold)
                Button(onClick = { store.triggerSync(true) }, enabled = !store.isSyncing) {
                    Text(if (store.isSyncing) "Đang tải..." else "Đồng bộ")
                }
            }
            if (store.syncStatusText.isNotEmpty()) {
                Text(store.syncStatusText, fontSize = 12.sp, color = if (store.syncStatusText.startsWith("Lỗi")) Color.Red else MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }

        items(months) { m ->
            Card(shape = RoundedCornerShape(16.dp)) {
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Tháng ${m.yearMonth}", fontWeight = FontWeight.Bold, fontSize = 16.sp)
                        Text("Tiết kiệm ${formatVnd(m.savingsVnd)}", color = Color(0xFF16A34A), fontWeight = FontWeight.Bold, fontSize = 13.sp)
                    }
                    HorizontalDivider(Modifier.padding(vertical = 4.dp))
                    DataLine("NLMT sản xuất", "%.2f kWh".format(m.pvKwh))
                    DataLine("NLMT cấp cho tải", "%.2f kWh".format(m.solarUsedKwh))
                    DataLine("Mua từ EVN", "%.2f kWh".format(m.gridImportKwh))
                    DataLine("Phát ngược lưới", "%.2f kWh".format(m.gridExportKwh))
                    DataLine("Tổng tiêu thụ", "%.2f kWh".format(m.totalLoadKwh))
                }
            }
        }
    }
}

@Composable
private fun DataLine(label: String, valStr: String) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        Text(label, fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(valStr, fontSize = 13.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable
fun CalculatorScreen(store: SolarStore) {
    val months = store.monthlyEconomics(12)
    val totalBase = months.sumOf { it.baselineBillVnd }
    val totalEvn = months.sumOf { it.evnBill.totalVnd }
    val totalSav = months.sumOf { it.savingsVnd }
    var customPrice by remember { mutableStateOf(store.settings.customUnitPriceVnd.toInt().toString()) }
    val focus = LocalFocusManager.current

    LazyColumn(
        modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp),
        contentPadding = PaddingValues(top = 12.dp, bottom = 104.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item { Text("Tính Tiền Điện EVN", fontSize = 22.sp, fontWeight = FontWeight.Bold) }

        item {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                MetricTile("Không có NLMT", formatVnd(totalBase), "Lũy tiến EVN", MaterialTheme.colorScheme.onSurface, Modifier.weight(1f))
                MetricTile("Phải trả EVN", formatVnd(totalEvn), "Gồm VAT ${store.settings.vatPercent}%", Color(0xFFF97316), Modifier.weight(1f))
            }
        }

        item {
            Card(shape = RoundedCornerShape(16.dp)) {
                Column(Modifier.padding(14.dp)) {
                    Text("Tổng tiết kiệm (bậc thang EVN)", fontSize = 13.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    Text(formatVnd(totalSav), fontSize = 24.sp, fontWeight = FontWeight.ExtraBold, color = Color(0xFF16A34A))
                }
            }
        }

        item {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(
                    value = customPrice,
                    onValueChange = { customPrice = it },
                    label = { Text("Đơn giá tùy chỉnh (đ/kWh)") },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                    singleLine = true,
                    modifier = Modifier.weight(1f),
                )
                Button(onClick = {
                    focus.clearFocus()
                    store.updateSettings(store.settings.copy(customUnitPriceVnd = customPrice.toDoubleOrNull() ?: 2500.0))
                }) {
                    Text("Tính lại")
                }
            }
        }

        items(months) { m ->
            Card(shape = RoundedCornerShape(14.dp)) {
                Column(Modifier.padding(14.dp)) {
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text("Tháng ${m.yearMonth}", fontWeight = FontWeight.Bold)
                        Text("Tiết kiệm ${formatVnd(m.savingsVnd)}", color = Color(0xFF16A34A), fontWeight = FontWeight.Bold)
                    }
                    Text("Không NLMT: ${formatVnd(m.baselineBillVnd)} • Trả EVN: ${formatVnd(m.evnBill.totalVnd)}", fontSize = 12.sp, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }
    }
}

@Composable
fun SettingsScreen(store: SolarStore) {
    var devId by remember(store.settings.deviceID) { mutableStateOf(store.settings.deviceID) }
    var ntfyUrl by remember(store.settings.ntfyServerURL) { mutableStateOf(store.settings.ntfyServerURL) }
    var ntfyTopic by remember(store.settings.ntfyTopic) { mutableStateOf(store.settings.ntfyTopic) }
    var ntfyEnabled by remember(store.settings.ntfyEnabled) { mutableStateOf(store.settings.ntfyEnabled) }
    var vatText by remember(store.settings.vatPercent) { mutableStateOf(store.settings.vatPercent.toString()) }
    val focus = LocalFocusManager.current

    LazyColumn(
        modifier = Modifier.fillMaxSize().padding(horizontal = 16.dp),
        contentPadding = PaddingValues(top = 12.dp, bottom = 104.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                Text("Cài Đặt", fontSize = 22.sp, fontWeight = FontWeight.Bold)
                TextButton(onClick = { focus.clearFocus() }) {
                    Text("Ẩn bàn phím")
                }
            }
        }

        item {
            Card(shape = RoundedCornerShape(16.dp)) {
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("Thiết bị Lumentree", fontWeight = FontWeight.Bold)
                    OutlinedTextField(
                        value = devId,
                        onValueChange = { devId = it },
                        label = { Text("Device ID") },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Characters),
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(onClick = {
                            focus.clearFocus()
                            store.saveDeviceIDAndConnect(devId)
                        }) {
                            Text("Save ID & Kết nối")
                        }
                        OutlinedButton(onClick = {
                            focus.clearFocus()
                            store.triggerSync(true)
                        }) {
                            Text("Đồng bộ 3 tháng")
                        }
                    }
                }
            }
        }

        item {
            Card(shape = RoundedCornerShape(16.dp)) {
                Column(Modifier.padding(14.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text("CẢNH BÁO HỆ THỐNG (Cloud ntfy)", fontWeight = FontWeight.Bold)
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween, verticalAlignment = Alignment.CenterVertically) {
                        Text("Bật cảnh báo ntfy")
                        Switch(checked = ntfyEnabled, onCheckedChange = { ntfyEnabled = it })
                    }
                    OutlinedTextField(value = ntfyUrl, onValueChange = { ntfyUrl = it }, label = { Text("Server URL") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    OutlinedTextField(value = ntfyTopic, onValueChange = { ntfyTopic = it }, label = { Text("Topic ntfy") }, singleLine = true, modifier = Modifier.fillMaxWidth())
                    OutlinedTextField(value = vatText, onValueChange = { vatText = it }, label = { Text("VAT (%)") }, keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal), singleLine = true, modifier = Modifier.fillMaxWidth())
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        Button(onClick = {
                            focus.clearFocus()
                            store.updateSettings(
                                store.settings.copy(
                                    ntfyEnabled = ntfyEnabled,
                                    ntfyServerURL = ntfyUrl,
                                    ntfyTopic = ntfyTopic,
                                    vatPercent = vatText.toDoubleOrNull() ?: 8.0,
                                )
                            )
                        }) {
                            Text("Lưu cài đặt")
                        }
                        OutlinedButton(onClick = {
                            focus.clearFocus()
                            store.testNtfy()
                        }) {
                            Text("Test ntfy")
                        }
                    }
                }
            }
        }
    }
}

@Composable
fun FloatingDock(selected: NavTab, onSelect: (NavTab) -> Unit, modifier: Modifier = Modifier) {
    Row(
        modifier = modifier
            .shadow(12.dp, CircleShape)
            .clip(CircleShape)
            .background(MaterialTheme.colorScheme.surface.copy(alpha = 0.94f))
            .padding(6.dp),
        horizontalArrangement = Arrangement.spacedBy(6.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        NavTab.entries.forEach { tab ->
            val isSel = tab == selected
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(if (isSel) Color(0xFF2563EB) else Color.Transparent)
                    .clickable { onSelect(tab) }
                    .padding(horizontal = if (isSel) 16.dp else 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Icon(tab.icon, contentDescription = tab.label, tint = if (isSel) Color.White else MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(20.dp))
                if (isSel) {
                    Text(tab.label, color = Color.White, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                }
            }
        }
    }
}
