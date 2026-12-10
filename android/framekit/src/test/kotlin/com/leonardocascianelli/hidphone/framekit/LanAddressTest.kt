package com.leonardocascianelli.hidphone.framekit

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

/** The choice of the address the LAN listener binds to, from the phone's (interface, IPv4 address) pairs. */
class LanAddressTest {
    @Test
    fun wifiWinsOverTheHotspot() {
        assertEquals("192.168.1.20", LanAddress.pick(listOf("ap0" to "192.168.43.1", "wlan0" to "192.168.1.20")))
    }

    @Test
    fun theHotspotServesWhenWifiHasNoAddress() {
        assertEquals(
            "192.168.43.1",
            LanAddress.pick(listOf("lo" to "127.0.0.1", "rmnet_data0" to "10.64.1.2", "ap0" to "192.168.43.1")),
        )
    }

    /** A carrier can hand out a private address too, so a private address alone is not enough. */
    @Test
    fun cellularVpnLoopbackEthernetAndUsbTetherAreNeverChosen() {
        assertNull(
            LanAddress.pick(
                listOf(
                    "lo" to "127.0.0.1", "rmnet_data0" to "10.64.1.2", "tun0" to "10.8.0.2",
                    "v4-rmnet_data0" to "192.0.0.4", "eth0" to "192.168.1.30", "rndis0" to "192.168.42.129",
                ),
            ),
        )
    }

    @Test
    fun aPublicAddressIsNeverChosen() {
        assertNull(LanAddress.pick(listOf("wlan0" to "203.0.113.5")))
        assertEquals("172.20.10.2", LanAddress.pick(listOf("wlan0" to "172.32.0.1", "swlan0" to "172.20.10.2")))
    }
}
