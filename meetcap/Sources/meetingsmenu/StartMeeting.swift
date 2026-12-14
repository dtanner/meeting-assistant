import Foundation

/// What the Start Meeting menu needs: the saved folders in the config file, whether a meeting is running, and a way to run `meet`.
enum StartMeeting {
    static let configFile = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/meeting-assistant/config.json")

    /// Names of the saved folders in the order of the file; none without a file, nil if it can't be read. `meet` reads the rest.
    static func folders(in file: URL = configFile) -> [String]? {
        struct Folder: Decodable { var name: String }
        struct Config: Decodable { var folders: [Folder]? }
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let data = try? Data(contentsOf: file), let config = try? JSONDecoder().decode(Config.self, from: data)
        else { return nil }
        return config.folders?.map(\.name) ?? []
    }

    /// The same check as `meet`: the last meeting's meetcap is alive.
    static func isRecording(in root: URL = Meeting.root) -> Bool {
        func text(_ file: URL) -> String? {
            (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let folder = text(root.appendingPathComponent(".current")),
              let pid = text(URL(fileURLWithPath: folder).appendingPathComponent("meetcap.pid")).flatMap(pid_t.init), pid > 0
        else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// `meet` in the "Meeting Assistant.app" around this one.
    static let meet = Bundle.main.bundleURL
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/meet/meet")

    /// Runs `meet`. `done` gets what it printed if it ended with an error, else nil.
    static func run(_ arguments: [String], done: @escaping @MainActor (String?) -> Void) {
        let process = Process()
        process.executableURL = meet
        process.arguments = arguments
        // An app gets a bare PATH, without Homebrew's python3.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        process.environment = environment
        let errors = Pipe()
        process.standardError = errors
        process.terminationHandler = { process in
            let text = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            let problem = process.terminationStatus == 0 ? nil : text.trimmingCharacters(in: .whitespacesAndNewlines)
            Task { @MainActor in done(problem) }
        }
        do {
            try process.run()
        } catch {
            let text = error.localizedDescription
            Task { @MainActor in done(text) }
        }
    }
}
