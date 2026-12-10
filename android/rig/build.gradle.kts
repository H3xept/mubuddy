// The emulated board: board commands over TCP become input on an Android emulator, and `rig run` drives the app there.
plugins {
    alias(libs.plugins.kotlin.jvm)
    application
}

application {
    mainClass.set("com.leonardocascianelli.hidphone.rig.MainKt")
    applicationName = "rig"
}

dependencies {
    implementation(project(":agentkit"))
    implementation(project(":boardkit"))
    testImplementation(libs.kotlin.test)
    testImplementation(libs.kotlinx.coroutines.test)
}
