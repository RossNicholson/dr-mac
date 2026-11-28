# The cask for RossNicholson/homebrew-tap (Casks/drmac.rb). The first release
# copies it into the tap; every release then bumps version and sha256 there.
cask "drmac" do
  version "0.1.0"
  sha256 "0000000000000000000000000000000000000000000000000000000000000000"

  url "https://github.com/RossNicholson/dr-mac/releases/download/v#{version}/DrMac-#{version}.dmg"
  name "Dr. Mac"
  desc "Antivirus scanner built on ClamAV"
  homepage "https://github.com/RossNicholson/dr-mac"

  depends_on macos: :sonoma

  app "Dr. Mac.app"

  uninstall quit: "com.rossnicholson.DrMac"

  zap trash: [
    "~/Library/Application Support/Dr. Mac",
    "~/Library/Caches/com.rossnicholson.DrMac",
    "~/Library/HTTPStorages/com.rossnicholson.DrMac",
    "~/Library/Preferences/com.rossnicholson.DrMac.plist",
    "~/Library/Saved Application State/com.rossnicholson.DrMac.savedState",
  ]
end
