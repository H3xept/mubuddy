package com.leonardocascianelli.hidphone.ui

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.clearText
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Cancel
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Warning
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedSecureTextField
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.agentkit.ReasoningEffort
import com.leonardocascianelli.hidphone.agentkit.check
import com.leonardocascianelli.hidphone.graph
import java.net.URI
import java.net.URISyntaxException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

/** Nil before a test, and after an edit that makes the last result stale. */
private sealed interface Check {
    data object Running : Check
    data object Passed : Check
    data class Failed(val reason: String) : Check
}

/**
 * The server, model and key of one model role. Each edit saves at once; Test sends one request to the endpoint as it
 * is. The text fields keep their own text, as a field needs at each key, and save what parses.
 */
@Composable
fun EndpointEditor(role: ModelRole, onClose: () -> Unit) {
    val settings = LocalContext.current.graph.settings
    val models by settings.models.collectAsStateWithLifecycle()
    val unsavedKeys by settings.unsavedKeys.collectAsStateWithLifecycle()
    val endpoint = models[role]
    val scope = rememberCoroutineScope()
    // The URL as typed. The endpoint takes it only when it parses, so a half-typed URL never reaches a request.
    var url by rememberSaveable { mutableStateOf(endpoint.baseUrl) }
    // Not saveable: the saved state of the activity would hold the key outside the Keystore. A recreated editor reads
    // the key again from the settings.
    val key = remember { TextFieldState(endpoint.apiKey) }
    LaunchedEffect(key) {
        snapshotFlow { key.text.toString() }.collect { text ->
            settings.setEndpoint(role, settings.models.value[role].copy(apiKey = text))
        }
    }
    // The reply limit as typed, or null before the first edit, when the field shows the stored limit. The endpoint
    // takes the text only when it is empty (no limit) or a positive integer.
    var limit by rememberSaveable { mutableStateOf<String?>(null) }
    var check by remember { mutableStateOf<Check?>(null) }
    var picking by rememberSaveable { mutableStateOf(false) }
    val validUrl = parse(url) != null
    LaunchedEffect(endpoint) { check = null }

    FullScreen(role.title, onClose) { padding ->
        Column(
            Modifier
                .padding(padding)
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(vertical = 8.dp),
        ) {
            Section(
                header = "Server",
                footer = if (validUrl) null else "Type the URL with https:// or http://.",
                footerColor = Tint.bad,
            ) {
                OutlinedTextField(
                    value = url,
                    onValueChange = { text ->
                        url = text
                        parse(text)?.let { settings.setEndpoint(role, settings.models.value[role].copy(baseUrl = it)) }
                    },
                    placeholder = { Text("https://…") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(16.dp),
                )
            }
            Section(header = "API key", footer = role.summary) {
                OutlinedSecureTextField(
                    state = key,
                    placeholder = { Text(if (endpoint.needsKey) "Required" else "Optional") },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(16.dp),
                )
                if (role in unsavedKeys) {
                    Item(
                        "The Keystore did not save this key. It works until the app quits.",
                        icon = Icons.Filled.Warning,
                        iconTint = Tint.warn,
                    )
                }
                if (key.text.isNotEmpty()) {
                    TextButton(
                        onClick = { key.clearText() },
                        modifier = Modifier.padding(start = 4.dp, bottom = 4.dp),
                    ) {
                        Text("Delete Key", color = MaterialTheme.colorScheme.error)
                    }
                }
            }
            Section(header = "Model", footer = "The list comes from the server, so set its URL and key first.") {
                Item(
                    endpoint.model.ifEmpty { "Choose a model" },
                    enabled = validUrl,
                    trailing = { Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null) },
                ) { picking = true }
            }
            if (role == ModelRole.CHAT) {
                val typed = limit
                Section(
                    header = "Replies",
                    footer = if (typed != null && !isLimit(typed)) {
                        "Type a whole number above 0, or leave the limit empty."
                    } else {
                        "Some models refuse None: pick Minimal for them. Thinking tokens count against the reply " +
                            "limit. A server that refuses JSON replies fails Test."
                    },
                    footerColor = if (typed != null && !isLimit(typed)) Tint.bad else Color.Unspecified,
                ) {
                    ChoiceItem(
                        "Thinking",
                        endpoint.reasoningEffort,
                        listOf(null) + ReasoningEffort.entries,
                        { effort -> effort?.wire?.replaceFirstChar { it.uppercase() } ?: "Server default" },
                    ) { settings.setEndpoint(role, endpoint.copy(reasoningEffort = it)) }
                    Item(
                        "Reply limit",
                        trailing = {
                            OutlinedTextField(
                                value = typed ?: endpoint.maxTokens?.toString().orEmpty(),
                                onValueChange = { text ->
                                    limit = text
                                    if (isLimit(text)) {
                                        settings.setEndpoint(role, settings.models.value[role].copy(maxTokens = text.toIntOrNull()))
                                    }
                                },
                                placeholder = { Text("None", textAlign = TextAlign.End, modifier = Modifier.fillMaxWidth()) },
                                singleLine = true,
                                textStyle = MaterialTheme.typography.bodyLarge.copy(textAlign = TextAlign.End),
                                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                                modifier = Modifier.width(120.dp),
                            )
                        },
                    )
                    Item(
                        "JSON replies",
                        trailing = { Switch(checked = endpoint.jsonMode, onCheckedChange = null) },
                        modifier = Modifier.toggleable(
                            value = endpoint.jsonMode,
                            role = Role.Switch,
                            onValueChange = { settings.setEndpoint(role, endpoint.copy(jsonMode = it)) },
                        ),
                    )
                }
            }
            Section {
                Button(
                    onClick = {
                        val tested = settings.models.value[role]
                        check = Check.Running
                        scope.launch {
                            val outcome = try {
                                role.check(tested)
                                Check.Passed
                            } catch (e: CancellationException) {
                                throw e
                            } catch (e: Exception) {
                                Check.Failed(e.message ?: e.toString())
                            }
                            // An edit during the test cleared the result; this one belongs to the old endpoint.
                            if (settings.models.value[role] == tested) check = outcome
                        }
                    },
                    enabled = check != Check.Running && validUrl,
                    modifier = Modifier.padding(16.dp),
                ) { Text("Test") }
                check?.let { CheckResult(it) }
            }
        }
    }

    if (picking) ModelPicker(role) { picking = false }
}

@Composable
private fun CheckResult(check: Check) {
    when (check) {
        Check.Running -> Item("Testing…", leading = { CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp) })
        Check.Passed -> Item("Works", icon = Icons.Filled.CheckCircle, iconTint = Tint.good)
        is Check.Failed -> Item(check.reason, icon = Icons.Filled.Cancel, iconTint = Tint.bad)
    }
}

private fun isLimit(text: String): Boolean = text.isEmpty() || (text.toIntOrNull() ?: 0) > 0

/** The URL when it is http or https with a host; null otherwise. */
private fun parse(text: String): String? {
    val uri = try {
        URI(text)
    } catch (_: URISyntaxException) {
        return null
    }
    if (uri.scheme != "https" && uri.scheme != "http") return null
    if (uri.host.isNullOrEmpty()) return null
    return text
}
