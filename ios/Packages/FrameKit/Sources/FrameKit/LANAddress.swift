import Foundation

public enum LANAddress {
    /// The IPv4 address of `interface` as dotted text, or `nil` if it has none. On iPhone, Wi-Fi is `en0`.
    public static func wifiIPv4(interface: String = "en0") -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return nil }
        defer { freeifaddrs(list) }
        for entry in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let ifa = entry.pointee
            guard let address = ifa.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: ifa.ifa_name) == interface else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            let result = getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            if result == 0 {
                return host.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }
            }
        }
        return nil
    }
}
