package com.huytranst.lumentreesolar

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.viewmodel.compose.viewModel

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContent {
            MaterialTheme {
                val store: SolarStore = viewModel()
                var currentTab by remember { mutableStateOf(NavTab.HOME) }
                val lifecycleOwner = LocalLifecycleOwner.current

                DisposableEffect(lifecycleOwner) {
                    val observer = LifecycleEventObserver { _, event ->
                        when (event) {
                            Lifecycle.Event.ON_RESUME -> store.onAppForeground()
                            Lifecycle.Event.ON_STOP -> store.onAppBackground()
                            else -> {}
                        }
                    }
                    lifecycleOwner.lifecycle.addObserver(observer)
                    onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
                }

                Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    Box(modifier = Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing)) {
                        when (currentTab) {
                            NavTab.HOME -> HomeScreen(store)
                            NavTab.DATA -> DataScreen(store)
                            NavTab.CALC -> CalculatorScreen(store)
                            NavTab.SETTINGS -> SettingsScreen(store)
                        }

                        FloatingDock(
                            selected = currentTab,
                            onSelect = { currentTab = it },
                            modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = 12.dp),
                        )

                        store.toastMessage?.let { msg ->
                            Surface(
                                shape = CircleShape,
                                shadowElevation = 8.dp,
                                modifier = Modifier.align(Alignment.TopCenter).padding(top = 12.dp),
                            ) {
                                Text(msg, modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp), style = MaterialTheme.typography.labelLarge)
                            }
                        }

                        if (store.needsDeviceSetup) {
                            DeviceSetupDialog(store)
                        }
                    }
                }
            }
        }
    }
}
