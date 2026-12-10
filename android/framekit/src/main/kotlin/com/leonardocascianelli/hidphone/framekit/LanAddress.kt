package com.leonardocascianelli.hidphone.framekit

import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.SocketException

/** The address the LAN listener binds to. */
object LanAddress {
    /**
     * The phone's private IPv4 address on Wi-Fi (`wlan*`), or on its hotspot (`ap*`, `swlan*`) when Wi-Fi has none,
     * as dotted text (`docs/protocol.md` section 2). `null` when there is none: Ethernet, USB tethering, cellular and
     * VPN interfaces are never chosen.
     */
    fun ipv4(): String? = pick(ipv4Interfaces())

    private const val WIFI = "wlan"
    private val hotspot = listOf("ap", "swlan")

    /**
     * Picks from (interface name, IPv4 address) pairs of up interfaces, in the order the system lists them. Only
     * private addresses (10/8, 172.16/12, 192.168/16) count.
     */
    internal fun pick(interfaces: List<Pair<String, String>>): String? {
        val candidates = interfaces.filter { (_, address) -> isPrivate(address) }
        return (
            candidates.firstOrNull { it.first.startsWith(WIFI) }
                ?: candidates.firstOrNull { (name, _) -> hotspot.any(name::startsWith) }
            )?.second
    }

    private fun isPrivate(address: String): Boolean {
        val octets = address.split('.').map { it.toIntOrNull() ?: return false }
        if (octets.size != 4) return false
        val (a, b) = octets
        return a == 10 || (a == 172 && b in 16..31) || (a == 192 && b == 168)
    }

    /** Every IPv4 address of every up interface, as (interface name, dotted text). */
    private fun ipv4Interfaces(): List<Pair<String, String>> = try {
        NetworkInterface.getNetworkInterfaces()?.toList().orEmpty()
            .filter { it.isUp }
            .flatMap { nic ->
                nic.inetAddresses.toList().filterIsInstance<Inet4Address>().map { nic.name to it.hostAddress }
            }
    } catch (_: SocketException) {
        emptyList()
    }
}
