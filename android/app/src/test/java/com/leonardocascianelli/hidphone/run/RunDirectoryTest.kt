package com.leonardocascianelli.hidphone.run

import java.io.File
import java.nio.file.Files
import java.util.Calendar
import java.util.TimeZone
import org.junit.After
import org.junit.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class RunDirectoryTest {
    private val root = Files.createTempDirectory("runs").toFile()

    @After
    fun cleanUp() {
        root.deleteRecursively()
    }

    @Test
    fun keepsTheNewestRunsWithTheNewOne() {
        val names = (1..5).map { "20261210-10000$it-000" }
        for (name in names.shuffled()) File(root, name).mkdirs()
        File(root, "index.html").writeText("<html>")

        val next = RunDirectory.next(root, kept = 3)

        assertEquals(names.takeLast(2).toSet(), root.listFiles { file -> file.isDirectory }!!.map { it.name }.toSet())
        assertTrue(File(root, "index.html").exists())
        assertEquals(root, next.parentFile)
    }

    @Test
    fun namesSortByTimeToTheMillisecond() {
        val calendar = Calendar.getInstance(TimeZone.getDefault()).apply {
            clear()
            set(2026, Calendar.DECEMBER, 10, 9, 5, 7)
            set(Calendar.MILLISECOND, 42)
        }
        assertEquals("20261210-090507-042", RunDirectory.next(root, kept = 20, now = calendar.time).name)
    }
}
