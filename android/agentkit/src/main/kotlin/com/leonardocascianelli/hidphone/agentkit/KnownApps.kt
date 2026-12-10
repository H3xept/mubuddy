package com.leonardocascianelli.hidphone.agentkit

/** What `open_app` learned about the phone's apps, as a step sees it. */
data class AppList(
    /** Names that `open_app` found among the launcher's apps, in this run or an earlier one; oldest first. */
    val installed: List<String> = emptyList(),
    /** Names that matched no app of the launcher in this run. */
    val missing: List<String> = emptyList(),
)

/**
 * The apps that `open_app` found or did not find. `FramePhone` writes it after each launch, and `AgentLoop` reads it
 * for each step. One instance serves one run: `missing` holds this run only, because the user can install an app
 * between two runs.
 *
 * A name is what the model wrote, so it is not the app's exact label. Names compare without case. Only a name of at
 * most [NAME_LIMIT] characters is kept, and each list keeps its [COUNT_LIMIT] newest names: both go into every
 * prompt.
 *
 * @param installed the names that earlier runs found.
 * @param save gets the installed names after each change, to store them for the next run.
 */
class KnownApps(installed: List<String> = emptyList(), private val save: ((List<String>) -> Unit)? = null) {
    private val lock = Any()
    private var installed = installed.filter { Graphemes.count(it) <= NAME_LIMIT }.takeLast(COUNT_LIMIT)
    private var missing = emptyList<String>()

    val list: AppList get() = synchronized(lock) { AppList(installed, missing) }

    /** The launcher has the app [name]. */
    fun found(name: String) {
        if (Graphemes.count(name) > NAME_LIMIT) return
        synchronized(lock) {
            missing = missing.filterNot { same(it, name) }
            if (installed.any { same(it, name) }) return
            installed = (installed + name).takeLast(COUNT_LIMIT)
            save?.invoke(installed)
        }
    }

    /** The launcher has no app [name]. A name that an earlier run found leaves the installed names: the app is gone. */
    fun absent(name: String) {
        if (Graphemes.count(name) > NAME_LIMIT) return
        synchronized(lock) {
            if (installed.any { same(it, name) }) {
                installed = installed.filterNot { same(it, name) }
                save?.invoke(installed)
            }
            if (missing.any { same(it, name) }) return
            missing = (missing + name).takeLast(COUNT_LIMIT)
        }
    }

    companion object {
        const val NAME_LIMIT = 40
        const val COUNT_LIMIT = 40

        private fun same(a: String, b: String): Boolean = a.lowercase() == b.lowercase()
    }
}
