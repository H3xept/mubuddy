import Foundation
import os

/// A child of the rig (`axe serve`, `axe stream-video`) in its own process group, so that a Ctrl+C in the terminal
/// reaches only simphone, which then stops its children itself. A child that exits while nobody stopped it ends the
/// rig, with every other child: the rig cannot work without AXe.
final class ChildProcess: Sendable {
    let pid: pid_t
    let name: String
    /// The child's standard input; nil when it reads none.
    let input: FileHandle?
    let output: FileHandle
    private let exited = DispatchSemaphore(value: 0)

    private static let live = OSAllocatedUnfairLock<[pid_t: ChildProcess]>(initialState: [:])

    private init(pid: pid_t, name: String, input: FileHandle?, output: FileHandle) {
        self.pid = pid
        self.name = name
        self.input = input
        self.output = output
    }

    /// Starts `executable` with `arguments`. With `errors`, its standard error is simphone's; without, it is dropped
    /// (`stream-video` writes a progress line every 5 frames there).
    static func launch(_ executable: URL, _ arguments: [String], input: Bool, errors: Bool) throws -> ChildProcess {
        let stdout = Pipe()
        let stdin = input ? Pipe() : nil
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        if let stdin {
            posix_spawn_file_actions_adddup2(&actions, stdin.fileHandleForReading.fileDescriptor, 0)
        } else {
            posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        }
        posix_spawn_file_actions_adddup2(&actions, stdout.fileHandleForWriting.fileDescriptor, 1)
        if errors {
            posix_spawn_file_actions_addinherit_np(&actions, 2)
        } else {
            posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", O_WRONLY, 0)
        }

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // A new process group; no other descriptor; default handlers for the signals simphone ignores.
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&attributes, 0)
        var defaults = sigset_t()
        sigemptyset(&defaults)
        for signal in [SIGINT, SIGTERM, SIGHUP, SIGPIPE] { sigaddset(&defaults, signal) }
        posix_spawnattr_setsigdefault(&attributes, &defaults)

        let argv = ([executable.path] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable.path, &actions, &attributes, argv, environ)
        guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EINVAL) }
        try stdin?.fileHandleForReading.close()
        try stdout.fileHandleForWriting.close()

        let child = ChildProcess(pid: pid, name: "axe \(arguments[0])", input: stdin?.fileHandleForWriting,
                                 output: stdout.fileHandleForReading)
        live.withLock { $0[child.pid] = child }
        Thread.detachNewThread { child.reap() }
        return child
    }

    /// Stops the child and its process group with SIGTERM, then SIGKILL after 2 s, and returns once it is gone.
    func stop() {
        guard Self.live.withLock({ $0.removeValue(forKey: pid) }) != nil else { return }
        kill(-pid, SIGTERM)
        if exited.wait(timeout: .now() + 2) == .timedOut {
            kill(-pid, SIGKILL)
            exited.wait()
        }
    }

    static func stopAll() {
        for child in live.withLock({ Array($0.values) }) {
            child.stop()
        }
    }

    private func reap() {
        var status: Int32 = 0
        while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
        let unexpected = Self.live.withLock { $0.removeValue(forKey: pid) } != nil
        exited.signal()
        guard unexpected else { return }
        log("\(name) exited with status \(status); stopping")
        AXe.stopAll()
        exit(1)
    }
}

/// One line on standard error, so that it does not mix with the frames or replies of a pipe.
public func log(_ message: String) {
    FileHandle.standardError.write(Data("simphone: \(message)\n".utf8))
}
