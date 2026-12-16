# Homebrew cask. packaging/stores/render.sh fills in the version and
# checksum; submit to Homebrew/homebrew-cask or keep in your own tap
# (see docs/stores.md).
cask "labrador" do
  version "@VERSION@"
  sha256 "@SHA_MACOS@"

  url "https://github.com/soloa715/labrador/releases/download/v#{version}/labrador-macos.dmg"
  name "Labrador"
  desc "Control your homelab, with Tailscale and WireGuard built in"
  homepage "https://github.com/soloa715/labrador"

  livecheck do
    url :url
    strategy :github_latest
  end

  # Labrador updates itself in place; let it.
  auto_updates true
  depends_on macos: ">= :sonoma"

  app "Labrador.app"

  zap trash: [
    "~/Library/Application Support/io.github.soloa715.labrador",
    "~/Library/Preferences/io.github.soloa715.labrador.plist",
  ]
end
