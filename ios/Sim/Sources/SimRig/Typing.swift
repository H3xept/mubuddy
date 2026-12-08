/// One step of a `type` on the simulator. AXe types text but has no key for a tab, so a tab is its own key press.
enum TypeStep: Equatable {
    case text(String)
    case tab
}

/// The steps that type `text` as the board does: every byte up to the first one with no US key.
/// `failure` is the board's error when such a byte stops the command; the steps before it still run.
func typingSteps(_ text: String) -> (steps: [TypeStep], failure: CommandFailure?) {
    let bytes = Array(text.utf8)
    let typeable = bytes.firstIndex { asciiKey($0) == nil } ?? bytes.count
    var steps: [TypeStep] = []
    for (index, run) in bytes[..<typeable].split(separator: UInt8(ascii: "\t"), omittingEmptySubsequences: false).enumerated() {
        if index > 0 { steps.append(.tab) }
        if !run.isEmpty { steps.append(.text(String(decoding: run, as: UTF8.self))) }
    }
    return (steps, typeable < bytes.count ? .typed(typeable, of: bytes.count) : nil)
}
