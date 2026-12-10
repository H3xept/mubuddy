package com.leonardocascianelli.hidphone.rig

import com.leonardocascianelli.hidphone.agentkit.ControlMethod
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import com.leonardocascianelli.hidphone.agentkit.ModelSettings
import com.leonardocascianelli.hidphone.agentkit.ReasoningEffort
import java.io.File
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.time.Duration.Companion.seconds
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.runTest

class EndpointVariablesTest {
    @Test
    fun unsetVariablesKeepTheDefaultEndpoints() {
        val models = modelSettings(emptyMap())
        for (role in ModelRole.entries) assertEquals(role.defaultEndpoint, models[role])
    }

    @Test
    fun theChatOptionsComeFromTheEnvironment() {
        val models = modelSettings(
            mapOf("HIDPHONE_CHAT_EFFORT" to "none", "HIDPHONE_CHAT_MAX_TOKENS" to "900", "HIDPHONE_CHAT_JSON" to "0"),
        )
        assertEquals(ReasoningEffort.OFF, models[ModelRole.CHAT].reasoningEffort)
        assertEquals(900, models[ModelRole.CHAT].maxTokens)
        assertFalse(models[ModelRole.CHAT].jsonMode)
        assertEquals(ModelRole.JEV.defaultEndpoint, models[ModelRole.JEV])
    }

    @Test
    fun theChatKeyFallsBackToOpenRouter() {
        val models = modelSettings(mapOf("OPENROUTER_API_KEY" to "or", "HIDPHONE_JEV_KEY" to "j"))
        assertEquals("or", models[ModelRole.CHAT].apiKey)
        assertEquals("j", models[ModelRole.JEV].apiKey)
        val own = modelSettings(mapOf("OPENROUTER_API_KEY" to "or", "HIDPHONE_CHAT_KEY" to "c"))
        assertEquals("c", own[ModelRole.CHAT].apiKey)
    }

    /** A value that the run cannot use stops it before the first step, like a bad URL, rather than run without it. */
    @Test
    fun aBadValueIsAnErrorThatNamesItsVariable() {
        val cases = listOf(
            "HIDPHONE_CHAT_EFFORT" to "fast", "HIDPHONE_CHAT_EFFORT" to "Low", "HIDPHONE_CHAT_MAX_TOKENS" to "0",
            "HIDPHONE_CHAT_MAX_TOKENS" to "-5", "HIDPHONE_CHAT_MAX_TOKENS" to "4k", "HIDPHONE_CHAT_JSON" to "yes",
            "HIDPHONE_CHAT_URL" to "",
        )
        for ((name, value) in cases) {
            val error = assertFailsWith<EndpointVariableError> { modelSettings(mapOf(name to value)) }
            assertTrue(error.message!!.startsWith("$name "), error.message)
        }
    }

    @Test
    fun namesTheVariableThatAMethodLacks() {
        val none = modelSettings(emptyMap())
        assertEquals(listOf("model needs Chat model: set HIDPHONE_CHAT_KEY"), none.missingHints(ControlMethod.MODEL))
        val chat = modelSettings(mapOf("OPENROUTER_API_KEY" to "k", "HIDPHONE_JEV_MODEL" to ""))
        assertEquals(emptyList(), chat.missingHints(ControlMethod.MODEL))
        assertEquals(listOf("modelWithJev needs Jev: set HIDPHONE_JEV_MODEL"), chat.missingHints(ControlMethod.MODEL_WITH_JEV))
        // A server on the user's own network takes no key.
        val local = modelSettings(mapOf("HIDPHONE_CHAT_URL" to "http://192.168.1.5:8080/v1"))
        assertEquals(emptyList(), local.missingHints(ControlMethod.MODEL))
    }
}

class LaunchTest {
    private val models = modelSettings(
        mapOf("HIDPHONE_CHAT_KEY" to "sk-secret", "HIDPHONE_JEV_KEY" to "jev-secret", "HIDPHONE_CHAT_EFFORT" to "low"),
    )

    private fun extras(arguments: List<String>): Map<String, String> {
        assertEquals(listOf("am", "start", "-S", "-n", "com.leonardocascianelli.hidphone/.MainActivity"), arguments.take(5))
        return arguments.drop(5).chunked(3).associate { (flag, name, value) ->
            assertEquals("--es", flag)
            name to value
        }
    }

    @Test
    fun startsTheRunWithTheDebugExtras() {
        val extras = extras(AppRun.launchArguments(RunRequest("Open Settings", ControlMethod.MODEL, models, 12)))
        assertEquals("sk-secret", extras["hidphone.chat_key"])
        assertEquals("jev-secret", extras["hidphone.jev_key"])
        assertEquals("low", extras["hidphone.chat_effort"])
        assertEquals("true", extras["hidphone.chat_json"])
        assertEquals("model", extras["hidphone.method"])
        assertEquals("true", extras["hidphone.capture"])
        assertEquals("Open Settings", extras["hidphone.goal"])
        assertEquals("12", extras["hidphone.step_limit"])
    }

    /** A run uses what the environment says and nothing of the app's own settings, as `simphone run` does. */
    @Test
    fun whatTheEnvironmentLeavesUnsetIsClearedInTheApp() {
        val extras = extras(AppRun.launchArguments(RunRequest("g", ControlMethod.MODEL, modelSettings(emptyMap()), null)))
        val chat = ModelRole.CHAT.defaultEndpoint
        val jev = ModelRole.JEV.defaultEndpoint
        assertEquals(
            mapOf(
                "hidphone.chat_url" to chat.baseUrl, "hidphone.chat_model" to chat.model, "hidphone.chat_key" to "",
                "hidphone.chat_effort" to "default", "hidphone.chat_max_tokens" to "default",
                "hidphone.chat_json" to "true", "hidphone.jev_url" to jev.baseUrl, "hidphone.jev_model" to jev.model,
                "hidphone.jev_key" to "", "hidphone.method" to "model", "hidphone.capture" to "true",
                "hidphone.goal" to "g",
            ),
            extras,
        )
    }

    @Test
    fun theEchoedLineHoldsNoKey() {
        val arguments = AppRun.launchArguments(RunRequest("Open Settings", ControlMethod.MODEL, models, null))
        val echoed = AppRun.redacted(arguments).joinToString(" ")
        assertFalse("secret" in echoed, echoed)
        assertTrue("--es hidphone.chat_key <redacted>" in echoed && "--es hidphone.jev_key <redacted>" in echoed, echoed)
        assertTrue("--es hidphone.goal Open Settings" in echoed, echoed)
        // An empty key shows as such: the run deletes the stored key.
        val cleared = AppRun.redacted(AppRun.launchArguments(RunRequest("g", ControlMethod.MODEL, ModelSettings(), null)))
        assertEquals("", cleared[cleared.indexOf("hidphone.chat_key") + 1])
    }

    @Test
    fun findsTheConsentButton() {
        val xml = """<?xml version='1.0' encoding='UTF-8' standalone='yes' ?><hierarchy rotation="0">""" +
            """<node index="0" text="Start recording or casting with HIDPhone?" bounds="[63,900][1017,1000]" />""" +
            """<node index="1" text="Cancel" resource-id="android:id/button2" bounds="[600,1500][780,1600]" />""" +
            """<node index="2" text="Start" resource-id="android:id/button1" class="android.widget.Button" """ +
            """clickable="true" bounds="[800,1500][1000,1600]" /></hierarchy>"""
        assertEquals(Pixel(900, 1550), AppRun.consentButton(xml))
        assertEquals(Pixel(5, 10), AppRun.consentButton("""<node text="START NOW" bounds="[0,0][10,20]"/>"""))
        assertNull(AppRun.consentButton("""<node text="Start recording?" bounds="[0,0][10,20]"/>"""))
    }
}

class StepLineTest {
    /** The lines `rig run` prints for a run directory of [steps] whose run.json is [info]. */
    private fun lines(steps: String, info: String = """{"goal":"g","end":"done","text":"Shown"}"""): List<String> = runBlocking {
        var started = false
        val adb = FakeAdb { command ->
            when {
                command.startsWith("am start") -> { started = true; ShellResult("", 0) }
                command.endsWith("ls files/Runs") -> ShellResult(if (started) "20261210-101600-123" else "", 0)
                command.endsWith("run.json") -> ShellResult(info, 0)
                command.endsWith("steps.jsonl") -> ShellResult(steps, 0)
                else -> ShellResult("", 0)
            }
        }
        val said = mutableListOf<String>()
        AppRun(adb, say = { said += it }, sleep = {}).run(RunRequest("g", ControlMethod.MODEL, ModelSettings(), null))
        said
    }

    @Test
    fun printsAStepAsSimphoneDoes() {
        val step = """{"step":3,"screen":"003.jpg","title":"Tap \"General\"","action":{"action":"tap","reason":"About is in General","target":"General"},""" +
            """"result":"ok","decide_s":2.1,"act_s":1.254,"trace":[{"name":"http","s":5.214,"status":200,"connection":"new","wait_s":4.8}]}"""
        assertEquals(
            listOf(
                "3. Tap \"General\" (About is in General) -> ok [decide 2.10 s, act 1.25 s]",
                "    http 5.21 s: connection=new status=200 wait_s=4.80",
                "done: Shown",
            ),
            lines(step + "\n"),
        )
    }

    @Test
    fun aSkipIsNoAction() {
        val step = """{"step":1,"screen":"001.jpg","action":"I think I should tap","result":"no JSON object in the reply","decide_s":0.5,"act_s":0}"""
        assertEquals(listOf("1. No action -> no JSON object in the reply [decide 0.50 s, act 0.00 s]", "done: Shown"), lines(step + "\n"))
    }

    @Test
    fun printsTheEventsThatNoStepTookAndTheEnd() {
        assertEquals(
            listOf("after the last step:", "    chat 1.00 s", "stopped: Stopped after 30 steps."),
            lines(
                """{"end_trace":[{"name":"chat","s":1}]}""" + "\n",
                """{"goal":"g","end":"stopped","text":"Stopped after 30 steps.","reason":"stepLimit"}""",
            ),
        )
    }

    @Test
    fun findsTheEndThatTheAppLogged() {
        val logcat = "--------- beginning of main\n" +
            "1765380000.100  4242  4242 I HIDPhone: run ended: Stopped after 2 steps\n" +
            "1765380100.250  4343  4343 I HIDPhone: started\n" +
            "1765380160.250  4343  4343 I HIDPhone: run ended: Done after 3 steps: Shown"
        assertEquals("Done after 3 steps: Shown", AppRun.loggedEnd(logcat, 1765380100))
        // An end of a run before this one does not count.
        assertNull(AppRun.loggedEnd(logcat.lines().take(3).joinToString("\n"), 1765380100))
    }
}

class AppRunTest {
    /** A device where the app writes one run of two steps; the first read of run.json sees it still going. */
    @Test
    fun followsTheNewRunToItsEnd() = runTest {
        var runJsonReads = 0
        var started = false
        val adb = FakeAdb { command ->
            when {
                command.startsWith("am start") -> { started = true; ShellResult("Starting: Intent { ... }", 0) }
                command.endsWith("ls files/Runs") ->
                    ShellResult(if (started) "20261210-101500-000\n20261210-101600-123" else "20261210-101500-000", 0)
                command.endsWith("run.json") -> ShellResult(
                    if (runJsonReads++ == 0) """{"goal":"g"}""" else """{"goal":"g","end":"done","text":"Shown"}""", 0,
                )
                command.endsWith("steps.jsonl") -> ShellResult(
                    if (runJsonReads == 1) """{"step":1,"screen":"001.jpg","title":"Go home","action":{"action":"home"},"result":"ok","decide_s":1,"act_s":1}""" + "\n" + """{"st"""
                    else """{"step":1,"screen":"001.jpg","title":"Go home","action":{"action":"home"},"result":"ok","decide_s":1,"act_s":1}""" + "\n" +
                        """{"step":2,"screen":"002.jpg","title":"Done","action":{"action":"done","summary":"Shown"},"result":"Shown","decide_s":1,"act_s":0}""" + "\n",
                    0,
                )
                else -> ShellResult("", 0)
            }
        }
        val said = mutableListOf<String>()
        val outcome = AppRun(adb, say = { said += it }, sleep = {}).run(RunRequest("g", ControlMethod.MODEL, ModelSettings(), null))
        assertEquals(AppRun.Outcome(0, "20261210-101600-123"), outcome)
        assertEquals(
            listOf(
                "1. Go home -> ok [decide 1.00 s, act 1.00 s]",
                "2. Done -> Shown [decide 1.00 s, act 0.00 s]",
                "done: Shown",
            ),
            said,
        )
        assertTrue(adb.commands.containsAll(AppRun.PREPARE))
    }

    @Test
    fun aRunWhoseAppDiedIsStopped() = runTest {
        var started = false
        val adb = FakeAdb { command ->
            when {
                command.startsWith("am start") -> { started = true; ShellResult("", 0) }
                command.endsWith("ls files/Runs") -> ShellResult(if (started) "20261210-101600-123" else "", if (started) 0 else 1)
                command.endsWith("run.json") -> ShellResult("""{"goal":"g"}""", 0)
                else -> ShellResult("", 0)
            }
        }
        val said = mutableListOf<String>()
        val outcome = AppRun(adb, say = { said += it }, sleep = {}).run(RunRequest("g", ControlMethod.MODEL, ModelSettings(), null))
        assertEquals(AppRun.Outcome(1, "20261210-101600-123"), outcome)
        assertEquals(listOf("stopped: the app ended without finishing the run"), said)
    }

    /** The app logged its end but could not write it into run.json: the run ends a read later, on the logged end. */
    @Test
    fun aRunWhoseLogHasNoEndEndsOnTheLoggedEnd() = runTest {
        var started = false
        var logcatReads = 0
        val adb = FakeAdb { command ->
            when {
                command == "date +%s" -> ShellResult("1765380100", 0)
                command.startsWith("am start") -> { started = true; ShellResult("", 0) }
                command.endsWith("ls files/Runs") -> ShellResult(if (started) "20261210-101600-123" else "", 0)
                command.endsWith("run.json") -> ShellResult("""{"goal":"g"}""", 0)
                command == AppRun.LOGCAT -> ShellResult(
                    if (logcatReads++ == 0) "" else "1765380160.250  4343  4343 I HIDPhone: run ended: Done after 3 steps: Shown", 0,
                )
                command.startsWith("pidof") -> ShellResult("4343", 0)
                else -> ShellResult("", 0)
            }
        }
        val said = mutableListOf<String>()
        val outcome = AppRun(adb, say = { said += it }, sleep = {}).run(RunRequest("g", ControlMethod.MODEL, ModelSettings(), null))
        assertEquals(AppRun.Outcome(0, "20261210-101600-123"), outcome)
        assertEquals(listOf("done: the app logged \"run ended: Done after 3 steps: Shown\", but its run log has no end"), said)
        assertEquals(3, adb.commands.count { it.endsWith("run.json") }, "one more read of run.json after the logged end")
    }

    @Test
    fun aRunThatDoesNotStartIsStatus2() = runTest {
        val adb = FakeAdb()
        val outcome = AppRun(adb, say = {}, sleep = { kotlinx.coroutines.delay(it) }, startTimeout = 3.seconds, clock = testScheduler.timeSource)
            .run(RunRequest("g", ControlMethod.MODEL, ModelSettings(), null))
        assertEquals(AppRun.Outcome(2, null), outcome)
    }
}

class CommandTest {
    @Test
    fun onlyAnEmulatorIsAccepted() {
        assertTrue(isEmulator("1,,ranchu\n"))
        assertTrue(isEmulator(",1,goldfish"))
        assertTrue(isEmulator(",,ranchu"))
        assertFalse(isEmulator(",,qcom"), "a real phone")
        assertFalse(isEmulator("0,0,"))
        assertFalse(isEmulator(""), "no answer")
    }

    @Test
    fun parsesTheCommandLine() {
        assertEquals(Command.Serve("emulator-5554", 8766), Command.parse(listOf("serve")))
        assertEquals(Command.Serve("emulator-5556", 9000), Command.parse(listOf("serve", "--serial", "emulator-5556", "--port", "9000")))
        assertEquals(
            Command.Run("Open Settings", ControlMethod.MODEL, 5, File("/tmp/r"), "emulator-5554", 8766),
            Command.parse(listOf("run", "--goal", "Open Settings", "--method", "model", "--step-limit", "5", "--log", "/tmp/r")),
        )
        assertEquals(ControlMethod.MODEL_WITH_JEV, (Command.parse(listOf("run", "--goal", "g")) as Command.Run).method)
        for (bad in listOf(
            listOf(), listOf("serve", "--port"), listOf("serve", "--port", "0"), listOf("run"), listOf("run", "--goal", " "),
            listOf("run", "--goal", "g", "--method", "fast"), listOf("run", "--goal", "g", "--step-limit", "0"),
            listOf("run", "--goal", "g", "--steps", "3"), listOf("serve", "serial", "x"),
        )) {
            assertNull(Command.parse(bad), bad.toString())
        }
    }
}
