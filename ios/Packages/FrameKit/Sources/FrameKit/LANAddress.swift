import Foundation

/// The address the LAN listener binds to.
public enum LANAddress {
    /// The phone's IPv4 address on a local network, as dotted text: Wi-Fi (`en0`) when it has an address,
    /// otherwise the Personal Hotspot bridge (`bridge100`) while the phone hosts a hotspot. `nil` when it has neither.
    public static func ipv4() -> String? {
        pick(from: ipv4Interfaces())
    }

    /// Only Wi-Fi and the hotspot bridge count, in that order, so the result is never a cellular (`pdp_ip*`),
    /// VPN (`utun*`) or loopback (`lo0`) address.
    static func pick(from interfaces: [(name: String, address: String)]) -> String? {
        for name in ["en0", "bridge100"] {
            if let match = interfaces.first(where: { $0.name == name }) { return match.address }
        }
        return nil
    }

    /// Every IPv4 address of every interface, as (interface name, dotted text).
    static func ipv4Interfaces() -> [(name: String, address: String)] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        return sequence(first: first, next: { $0.pointee.ifa_next }).compactMap { entry in
            let ifa = entry.pointee
            guard let address = ifa.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { return nil }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else {
                return nil
            }
            return (String(cString: ifa.ifa_name), host.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        }
    }
}
