# Homebrew cask for Barista. Lives in the pedrosousa13/homebrew-tap repo as
# Casks/barista.rb; kept here as the source of truth to copy on each release.
# Update `version` and `sha256` from `scripts/release.sh` output, then the
# release artifact URL resolves automatically.
cask "barista" do
  version "0.3.0"
  sha256 "cf964a70ea90afa866f14db3d3cd885ace4dcae895092360c3fc2ac9016e2af0"

  url "https://github.com/pedrosousa13/barista/releases/download/v#{version}/Barista-#{version}-arm64-mac.zip"
  name "Barista"
  desc "Prevents the system from sleeping while AI coding agents are working"
  homepage "https://github.com/pedrosousa13/barista"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on macos: :ventura

  app "Barista.app"

  zap trash: [
    "~/Library/Preferences/io.github.pedrosousa13.barista.plist",
    "~/Library/Saved Application State/io.github.pedrosousa13.barista.savedState",
  ]
end
