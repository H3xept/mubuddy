package com.leonardocascianelli.hidphone

import android.app.Application
import com.leonardocascianelli.hidphone.agentkit.AppLauncher
import com.leonardocascianelli.hidphone.agentkit.ImageCodec
import com.leonardocascianelli.hidphone.agentkit.ScreenReader
import com.leonardocascianelli.hidphone.model.AgentSettings
import com.leonardocascianelli.hidphone.model.BoardModel
import com.leonardocascianelli.hidphone.model.CaptureModel
import com.leonardocascianelli.hidphone.platform.BitmapCodec
import com.leonardocascianelli.hidphone.platform.InstalledApps
import com.leonardocascianelli.hidphone.platform.MlKitScreenReader
import com.leonardocascianelli.hidphone.run.RunModel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob

/** The app's objects, one each for the process's life: what `HIDPhoneApp` holds on iOS. */
class AppGraph(app: Application) {
    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    val settings = AgentSettings(app)
    val capture = CaptureModel(app, scope)
    val board = BoardModel(app, scope)
    val codec: ImageCodec = BitmapCodec
    // The first read loads ML Kit's model: it happens now, and not during a run.
    val reader: ScreenReader = MlKitScreenReader().apply { warmUp() }
    val launcher: AppLauncher = InstalledApps(app)
    val run = RunModel(app, scope, settings, capture.client, board.session, codec, reader, launcher)
}
