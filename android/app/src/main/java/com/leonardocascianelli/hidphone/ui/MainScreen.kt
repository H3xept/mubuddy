package com.leonardocascianelli.hidphone.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Sensors
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.Icon
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector

private enum class Tab(val title: String, val icon: ImageVector) {
    AGENT("Agent", Icons.Filled.AutoAwesome),
    STATUS("Status", Icons.Filled.Sensors),
    SETTINGS("Settings", Icons.Filled.Settings),
}

/** The three tabs. Each keeps its scroll position and its open screens while another one shows. */
@Composable
fun MainScreen() {
    var tab by rememberSaveable { mutableStateOf(Tab.AGENT) }
    val tabs = rememberSaveableStateHolder()
    Scaffold(
        // Each tab's own bar takes the status bar; this one only lifts the tabs above the navigation bar.
        contentWindowInsets = WindowInsets(0),
        bottomBar = {
            NavigationBar {
                Tab.entries.forEach { entry ->
                    NavigationBarItem(
                        selected = entry == tab,
                        onClick = { tab = entry },
                        icon = { Icon(entry.icon, contentDescription = null) },
                        label = { Text(entry.title) },
                    )
                }
            }
        },
    ) { padding ->
        Box(
            Modifier
                .padding(padding)
                .consumeWindowInsets(padding),
        ) {
            tabs.SaveableStateProvider(tab) {
                when (tab) {
                    Tab.AGENT -> AgentScreen()
                    Tab.STATUS -> StatusScreen()
                    Tab.SETTINGS -> SettingsScreen()
                }
            }
        }
    }
}
