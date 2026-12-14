import Foundation

/// `~/.config/meeting-assistant/config.json`. Every key is optional; a missing file means all defaults.
struct Config: Codable, Equatable {
    /// Your name, as the speaker of the mic lines. Defaults to the first name of the macOS account.
    var userName = NSFullUserName().split(separator: " ").first.map(String.init) ?? "Me"
    var wakePhrases = ["Hey Otto"]
    /// Modifiers and a key joined by `+`: `ctrl+opt+o`, `cmd+shift+space`, `f13`.
    var hotkey = "ctrl+opt+o"
    /// Bundle IDs (helpers included) or executable names of the call apps.
    var callApps = ["com.microsoft.teams2", slackBundleID]
    /// Minutes between notes ticks; 0 turns them off.
    var notesIntervalMinutes = 10.0
    /// Reminders that ask whether to end the meeting; 0 turns one off. Minutes after the call app let go of the mic,
    /// minutes without a transcript line, and hours of recording (then every hour).
    var callEndedReminderMinutes = 2.0
    var quietReminderMinutes = 15.0
    var longMeetingReminderHours = 3.0
    /// Days to keep transcript.txt, asks.txt and meetcap.log (used by `meet`).
    var retentionDays = 7
    /// Model of the meeting session (used by `meet`).
    var defaultModel = "claude-sonnet-5-5"
    /// Folders the meeting session may read without asking (used by `meet`).
    var codeDirs = ["~/code"]
    /// 1-based mic channel when echo cancellation is off.
    var micChannel = 1

    static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".config/meeting-assistant/config.json")

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func value<T: Decodable>(_ key: CodingKeys, _ fallback: T) throws -> T {
            try c.decodeIfPresent(T.self, forKey: key) ?? fallback
        }
        let d = Config()
        userName = try value(.userName, d.userName)
        wakePhrases = try value(.wakePhrases, d.wakePhrases)
        hotkey = try value(.hotkey, d.hotkey)
        callApps = try value(.callApps, d.callApps)
        notesIntervalMinutes = try value(.notesIntervalMinutes, d.notesIntervalMinutes)
        callEndedReminderMinutes = try value(.callEndedReminderMinutes, d.callEndedReminderMinutes)
        quietReminderMinutes = try value(.quietReminderMinutes, d.quietReminderMinutes)
        longMeetingReminderHours = try value(.longMeetingReminderHours, d.longMeetingReminderHours)
        retentionDays = try value(.retentionDays, d.retentionDays)
        defaultModel = try value(.defaultModel, d.defaultModel)
        codeDirs = try value(.codeDirs, d.codeDirs)
        micChannel = try value(.micChannel, d.micChannel)
    }

    static func load(from url: URL = Config.url) throws -> Config {
        guard FileManager.default.fileExists(atPath: url.path) else { return Config() }
        let config: Config
        do {
            config = try JSONDecoder().decode(Config.self, from: Data(contentsOf: url))
        } catch {
            throw MeetcapError("cannot read \(url.path): \(error)")
        }
        guard !config.userName.trimmingCharacters(in: .whitespaces).isEmpty,
              config.userName.rangeOfCharacter(from: CharacterSet(charactersIn: ":").union(.newlines)) == nil
        else { throw MeetcapError("\(url.path): userName is empty or has a colon or line break") }
        guard config.notesIntervalMinutes >= 0 else { throw MeetcapError("\(url.path): notesIntervalMinutes is negative") }
        guard min(config.callEndedReminderMinutes, config.quietReminderMinutes, config.longMeetingReminderHours) >= 0
        else { throw MeetcapError("\(url.path): a reminder time is negative") }
        guard config.micChannel >= 1 else { throw MeetcapError("\(url.path): micChannel starts at 1") }
        return config
    }
}
