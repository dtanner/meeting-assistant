cask "meeting-assistant" do
  version "@VERSION@"
  sha256 "@SHA256@"

  url "https://github.com/dtanner/meeting-assistant/releases/download/#{version}/meeting-assistant-#{version}.dmg"
  name "Meeting Assistant"
  desc "Live meeting assistant with on-device transcription and Claude Code"
  homepage "https://github.com/dtanner/meeting-assistant"

  depends_on arch: :arm64
  depends_on macos: :sonoma

  app "Meeting Assistant.app"
  binary "#{appdir}/Meeting Assistant.app/Contents/Resources/meet/meet"

  zap trash: [
    "~/.config/meeting-assistant",
    "~/Library/Preferences/com.dantanner.meetcap.plist",
  ]

  caveats <<~EOS
    Needs macOS 14.4 or later, and Claude Code installed and logged in.

    Before your first meeting, open Meeting Assistant once from Applications so macOS
    asks its "downloaded from the Internet" question, then run:
      meet start "test"
    It downloads about 1 GB of speech models and asks for permissions. See:
      https://github.com/dtanner/meeting-assistant#permissions

    Meetings in ~/Meetings are never removed by Homebrew.
  EOS
end
