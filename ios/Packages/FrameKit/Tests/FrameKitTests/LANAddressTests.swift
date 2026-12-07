import Testing
@testable import FrameKit

/// The choice of the address the LAN listener binds to, from the phone's (interface, IPv4 address) pairs.
struct LANAddressTests {
    @Test func wifiWinsOverTheHotspot() {
        #expect(LANAddress.pick(from: [("bridge100", "172.20.10.1"), ("en0", "192.168.1.20")]) == "192.168.1.20")
    }

    @Test func theHotspotServesWhenWiFiHasNoAddress() {
        #expect(LANAddress.pick(from: [("lo0", "127.0.0.1"), ("pdp_ip0", "10.64.1.2"), ("bridge100", "172.20.10.1")]) == "172.20.10.1")
    }

    @Test func cellularVPNAndLoopbackAreNeverChosen() {
        #expect(LANAddress.pick(from: [("lo0", "127.0.0.1"), ("pdp_ip0", "10.64.1.2"), ("utun3", "10.8.0.2")]) == nil)
    }
}
