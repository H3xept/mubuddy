package com.leonardocascianelli.hidphone.run

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.RemoteInput
import androidx.core.content.ContextCompat
import com.leonardocascianelli.hidphone.agentkit.RunStatus
import com.leonardocascianelli.hidphone.graph

/**
 * Tells the user about the run while HIDPhone is not in front, as on the phone once the agent leaves the app. Two
 * channels:
 * - `run_status` (low importance, silent): one ongoing notification during the run that shows its [RunStatus] with a
 *   Stop action, the Live Activity's job on iOS.
 * - `run` (default importance): a question, whose reply field answers it, and the end of the run, titled by its
 *   [RunStatus] (Done, Stuck, Gave up). In front the Agent tab shows both, so these are posted only while the app is
 *   away.
 *
 * Without the notification permission nothing is posted, and nothing fails.
 */
class RunNotifier(context: Context, private val isAway: () -> Boolean) {
    private val context = context.applicationContext
    private val manager = NotificationManagerCompat.from(this.context)

    /** The number of the open question. A reply to another one is stale and goes nowhere. */
    private var question: Int? = null
    private var questions = 0

    init {
        val system = this.context.getSystemService(NotificationManager::class.java)
        system.createNotificationChannels(
            listOf(
                NotificationChannel(STATUS_CHANNEL, "Agent run", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "What the agent does during a run."
                    setShowBadge(false)
                },
                NotificationChannel(ALERT_CHANNEL, "Agent questions and ends", NotificationManager.IMPORTANCE_DEFAULT)
                    .apply { description = "A question of the agent, and the end of a run, while HIDPhone is not in front." },
            ),
        )
    }

    /** Shows the run's status in the ongoing notification. [started] is the run's start, epoch ms. */
    fun show(status: RunStatus, goal: String, started: Long) {
        val builder = NotificationCompat.Builder(context, STATUS_CHANNEL)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentTitle(status.title)
            .setContentText(status.detail.ifEmpty { goal })
            .setStyle(NotificationCompat.BigTextStyle().bigText(listOf(status.detail, goal).filter { it.isNotEmpty() }.joinToString("\n")))
            .setSubText("Step ${status.step}")
            .setWhen(started)
            .setUsesChronometer(true)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setContentIntent(openApp())
        if (status.kind != RunStatus.Kind.STOPPING) {
            builder.addAction(0, "Stop", broadcast(ACTION_STOP, Intent()))
        }
        post(STATUS_ID, builder)
    }

    fun ask(question: String, goal: String) {
        if (!isAway()) return
        val number = ++questions
        this.question = number
        val input = RemoteInput.Builder(ANSWER_KEY).setLabel("Your answer").build()
        val answer = NotificationCompat.Action.Builder(
            0,
            "Answer",
            broadcast(ACTION_ANSWER, Intent().putExtra(EXTRA_QUESTION, number), request = number, mutable = true),
        ).addRemoteInput(input).setAllowGeneratedReplies(false).build()
        post(
            QUESTION_ID,
            NotificationCompat.Builder(context, ALERT_CHANNEL)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle("The agent asks")
                .setSubText(goal)
                .setContentText(question)
                .setStyle(NotificationCompat.BigTextStyle().bigText(question))
                .setCategory(NotificationCompat.CATEGORY_MESSAGE)
                .setContentIntent(openApp())
                .setAutoCancel(true)
                .addAction(answer),
        )
    }

    /** True when [number] is the open question. */
    fun isOpen(number: Int): Boolean = number == question

    /** Removes the question's notification: it was answered, or its run ended. */
    fun clearQuestion() {
        question = null
        manager.cancel(QUESTION_ID)
    }

    /** Removes the ongoing notification, and posts the end while the app is away. */
    fun ended(status: RunStatus, goal: String) {
        clearQuestion()
        manager.cancel(STATUS_ID)
        if (!isAway()) return
        post(
            END_ID,
            NotificationCompat.Builder(context, ALERT_CHANNEL)
                .setSmallIcon(android.R.drawable.ic_dialog_info)
                .setContentTitle(status.title)
                .setSubText(goal)
                .setContentText(status.detail.ifEmpty { "The run ended after ${status.step} steps." })
                .setStyle(NotificationCompat.BigTextStyle().bigText(status.detail.ifEmpty { "The run ended after ${status.step} steps." }))
                .setContentIntent(openApp())
                .setAutoCancel(true),
        )
    }

    /** Removes the end of the last run: the user is back in the app, whose Agent tab shows it. */
    fun dismissEnd() {
        manager.cancel(END_ID)
    }

    private fun post(id: Int, builder: NotificationCompat.Builder) {
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) return
        try {
            manager.notify(id, builder.build())
        } catch (_: SecurityException) {
        }
    }

    private fun openApp(): PendingIntent? = context.packageManager.getLaunchIntentForPackage(context.packageName)?.let {
        PendingIntent.getActivity(context, 0, it, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    /**
     * [request] tells PendingIntents of one action apart: each question has its own, so that an older notification's
     * Answer keeps its own question number and goes nowhere.
     */
    private fun broadcast(action: String, intent: Intent, request: Int = 0, mutable: Boolean = false): PendingIntent {
        intent.setClass(context, RunActionReceiver::class.java).setAction(action)
        // A RemoteInput fills its answer into the intent, which needs a mutable PendingIntent.
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            if (mutable) PendingIntent.FLAG_MUTABLE else PendingIntent.FLAG_IMMUTABLE
        return PendingIntent.getBroadcast(context, request, intent, flags)
    }

    internal companion object {
        const val STATUS_CHANNEL = "run_status"
        const val ALERT_CHANNEL = "run"
        const val STATUS_ID = 1
        const val QUESTION_ID = 2
        const val END_ID = 3
        const val ACTION_ANSWER = "com.leonardocascianelli.hidphone.run.ANSWER"
        const val ACTION_STOP = "com.leonardocascianelli.hidphone.run.STOP"
        const val ANSWER_KEY = "answer"
        const val EXTRA_QUESTION = "question"
    }
}

/** The Answer and Stop actions of the run's notifications. */
class RunActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val run = context.graph.run
        when (intent.action) {
            RunNotifier.ACTION_STOP -> run.stop()
            RunNotifier.ACTION_ANSWER -> {
                val text = RemoteInput.getResultsFromIntent(intent)?.getCharSequence(RunNotifier.ANSWER_KEY)
                    ?.toString()?.trim().orEmpty()
                run.answer(intent.getIntExtra(RunNotifier.EXTRA_QUESTION, -1), text)
            }
        }
    }
}
