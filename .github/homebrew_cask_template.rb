cask "kitsura-connect" do
  version "VERSION"

  on_macos do
    arch arm: "arm64", intel: "amd64"

    sha256 arm:   "ARM_SHA256",
           intel: "AMD_SHA256"

    url "https://github.com/chen08209/FlClash/releases/download/v#{version}/KitsuraConnect-#{version}-macos-#{arch}.dmg"
  end

  name "Kitsura Connect"
  desc "Multi-platform proxy client based on ClashMeta"
  homepage "https://github.com/chen08209/FlClash"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on :macos

  app "KitsuraConnect.app"

  postflight_steps do
    run "/usr/bin/xattr",
        args:           ["-rd", "com.apple.quarantine", "{{appdir}}/KitsuraConnect.app"],
        writable_paths: ["KitsuraConnect.app"],
        writable_base:  :appdir
  end

  uninstall quit: "io.kitsura.connect"

  zap trash: [
    "~/Library/Application Support/io.kitsura.connect",
    "~/Library/Caches/io.kitsura.connect",
    "~/Library/Preferences/io.kitsura.connect.plist",
    "~/Library/Saved Application State/io.kitsura.connect.savedState",
  ]
end
