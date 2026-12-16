import Foundation

/// A folder the user often has meetings about. `otto` expands a `~` in the path.
struct SavedFolder: Decodable, Equatable {
    var name: String
    var path: String
}

/// What the Start Meeting menu needs: the saved folders in the config file, whether a meeting is running, and a way to run `otto`.
enum StartMeeting {
    static let configFile: URL = {
        // `~/.config/meeting-assistant` until version 0.6.0. Moved as meetcap's Config.moveOldFolder does.
        let config = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
        let old = config.appendingPathComponent("meeting-assistant"), new = config.appendingPathComponent("otto")
        let files = FileManager.default
        if (try? files.attributesOfItem(atPath: old.path)) != nil, (try? files.attributesOfItem(atPath: new.path)) == nil {
            try? files.moveItem(at: old, to: new)
        }
        return new.appendingPathComponent("config.json")
    }()

    /// The saved folders in the order of the file; none without a file, nil if it can't be read.
    static func folders(in file: URL = configFile) -> [SavedFolder]? {
        struct Config: Decodable { var folders: [SavedFolder]? }
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        guard let data = try? Data(contentsOf: file), let config = try? JSONDecoder().decode(Config.self, from: data)
        else { return nil }
        return config.folders ?? []
    }

    /// The same check as `otto`: the last meeting's meetcap is alive.
    static func isRecording(in root: URL = Meeting.root) -> Bool {
        func text(_ file: URL) -> String? {
            (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let folder = text(root.appendingPathComponent(".current")),
              let pid = text(URL(fileURLWithPath: folder).appendingPathComponent("meetcap.pid")).flatMap(pid_t.init), pid > 0
        else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }

    /// `otto` in the "Otto.app" around this one.
    static let meet = Bundle.main.bundleURL
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/otto/otto")

    /// Runs `otto`. `done` gets what it printed if it ended with an error, else nil.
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
