package com.leonardocascianelli.hidphone

import android.app.Application
import android.content.Context

class HIDPhoneApplication : Application() {
    /** The app's models, created once per process before any activity, service or receiver runs. */
    lateinit var graph: AppGraph
        private set

    override fun onCreate() {
        super.onCreate()
        graph = AppGraph(this)
    }
}

val Context.graph: AppGraph get() = (applicationContext as HIDPhoneApplication).graph
