# Homebrew cask template (docs/10 §8). scripts/update-cask.sh fills in `version` and `sha256`
# and commits the result to the tap, neriat/homebrew-tap (Casks/magic-touch.rb).
# Install: brew install --cask neriat/tap/magic-touch
cask "magic-touch" do
  version "1.0.0"
  sha256 :no_check # replaced with the DMG's SHA-256 by scripts/update-cask.sh

  url "https://github.com/neriat/magic-touch/releases/download/v#{version}/MagicTouch-#{version}.dmg"
  name "Magic Touch"
  desc "Custom trackpad gestures with zones, finger counts and per-app profiles"
  homepage "https://github.com/neriat/magic-touch"

  livecheck do
    url "https://neriat.github.io/magic-touch/appcast.xml"
    strategy :sparkle
  end

  auto_updates true
  depends_on arch: :arm64
  depends_on macos: ">= :tahoe"

  app "Magic Touch.app"

  uninstall quit: "com.magictouch.app"

  zap trash: [
    "~/Library/Application Support/MagicTouch",
    "~/Library/Caches/com.magictouch.app",
    "~/Library/HTTPStorages/com.magictouch.app",
    "~/Library/Logs/MagicTouch",
    "~/Library/Preferences/com.magictouch.app.plist",
  ]
end
