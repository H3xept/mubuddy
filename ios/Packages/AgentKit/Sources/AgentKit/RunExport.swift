import Foundation

/// Packs run logs as one zip file to take off the phone: each run directory with its report, its step log and its
/// screenshots. The zip goes into a temporary directory that the next export empties.
public enum RunExport {
    /// Writes report.html into the run directory, then zips the directory as `<directory name>.zip`.
    public static func archive(run directory: URL) throws -> URL {
        try RunReport.write(RunLog(directory: directory))
        return try zip(directory, as: directory.lastPathComponent)
    }

    /// Writes report.html into each run directory under `root` and index.html into `root`, then zips `root` as
    /// `<name>.zip`.
    public static func archive(runs root: URL, as name: String) throws -> URL {
        let logs = RunLog.all(in: root)
        for log in logs {
            try RunReport.write(log)
        }
        try RunReport.writeIndex(logs, in: root)
        return try zip(root, as: name)
    }

    /// Zips `directory` with the system's own archiver, which `NSFileCoordinator` runs for `.forUploading`. The zip
    /// holds the directory itself, so it unpacks into one folder.
    static func zip(_ directory: URL, as name: String) throws -> URL {
        let files = FileManager.default
        let exports = files.temporaryDirectory.appending(path: "RunExport")
        try? files.removeItem(at: exports)
        try files.createDirectory(at: exports, withIntermediateDirectories: true)
        let destination = exports.appending(path: "\(name).zip")
        var coordination: NSError?
        var copy: Result<Void, any Error> = .failure(RunLogError("the system did not zip \(directory.lastPathComponent)"))
        // The zip that the block gets exists only until the block returns.
        NSFileCoordinator().coordinate(readingItemAt: directory, options: .forUploading, error: &coordination) { zip in
            copy = Result { try files.copyItem(at: zip, to: destination) }
        }
        if let coordination { throw coordination }
        try copy.get()
        return destination
    }
}
