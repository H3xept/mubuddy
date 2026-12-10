package com.leonardocascianelli.hidphone.ui

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Search
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.leonardocascianelli.hidphone.agentkit.ModelOption
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.agentkit.models
import com.leonardocascianelli.hidphone.graph
import kotlinx.coroutines.CancellationException

private sealed interface Load {
    data object Loading : Load
    data class Loaded(val options: List<ModelOption>) : Load
    data class Failed(val reason: String) : Load
}

/** The models that the role's server lists, to pick one. A tap saves the choice and goes back. */
@Composable
fun ModelPicker(role: ModelRole, onClose: () -> Unit) {
    val settings = LocalContext.current.graph.settings
    var load by remember { mutableStateOf<Load>(Load.Loading) }
    var query by rememberSaveable { mutableStateOf("") }
    // Raised by Try Again, which loads the list once more.
    var attempt by remember { mutableIntStateOf(0) }
    LaunchedEffect(attempt) {
        load = Load.Loading
        load = try {
            Load.Loaded(role.models(settings.models.value[role]))
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            Load.Failed(e.message ?: e.toString())
        }
    }

    FullScreen("Model", onClose) { padding ->
        Column(
            Modifier
                .padding(padding)
                .imePadding(),
        ) {
            OutlinedTextField(
                value = query,
                onValueChange = { query = it },
                placeholder = { Text("Search models") },
                leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(autoCorrectEnabled = false),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp),
            )
            when (val state = load) {
                Load.Loading -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
                is Load.Failed -> Section(footer = "The list comes from the server. Check its URL and key.") {
                    Item(state.reason, icon = Icons.Filled.Cancel, iconTint = Tint.bad)
                    TextButton(onClick = { attempt++ }, modifier = Modifier.padding(start = 8.dp)) { Text("Try Again") }
                }
                is Load.Loaded -> {
                    val shown = state.options.filter { it.matches(query) }
                    val current = settings.models.value[role].model
                    LazyColumn(Modifier.fillMaxSize()) {
                        if (shown.isEmpty()) {
                            item {
                                Text(
                                    if (state.options.isEmpty()) "The server lists no model that reads images." else "No model matches.",
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(16.dp),
                                )
                            }
                        }
                        items(shown, key = { it.id }) { option ->
                            Item(
                                option.name,
                                supporting = listOfNotNull(option.id.takeIf { it != option.name }, option.detail)
                                    .joinToString("\n")
                                    .ifEmpty { null },
                                trailing = if (option.id == current) {
                                    { Icon(Icons.Filled.Check, contentDescription = "Current", tint = MaterialTheme.colorScheme.primary) }
                                } else {
                                    null
                                },
                            ) {
                                settings.setEndpoint(role, settings.models.value[role].copy(model = option.id))
                                onClose()
                            }
                        }
                    }
                }
            }
        }
    }
}

private fun ModelOption.matches(query: String): Boolean =
    query.isEmpty() || id.contains(query, ignoreCase = true) || name.contains(query, ignoreCase = true)
