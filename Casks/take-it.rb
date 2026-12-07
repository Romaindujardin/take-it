cask "take-it" do
  version "1.0.0"
  sha256 "0db9d0ea6da7b2309db902d980546ab6775a4095bfc757a326e184ce7ea513ed"

  url "https://github.com/Romaindujardin/take-it/releases/download/v#{version}/Take-It-#{version}-macos-arm64.zip"
  name "Take It"
  desc "Video and audio downloader built on yt-dlp and ffmpeg"
  homepage "https://github.com/Romaindujardin/take-it"

  livecheck do
    url :url
    strategy :github_latest
  end

  depends_on arch: :arm64
  depends_on formula: "ffmpeg"
  depends_on formula: "yt-dlp"
  depends_on macos: :ventura

  app "Take It.app"

  zap trash: [
    "~/Library/Application Support/Take It",
    "~/Library/Caches/com.romain.takeit",
    "~/Library/HTTPStorages/com.romain.takeit",
    "~/Library/Preferences/com.romain.takeit.plist",
    "~/Library/WebKit/com.romain.takeit",
  ]

  caveats <<~EOS
    Take It is ad-hoc signed and not notarized. On first launch, right-click
    Take It in Applications and choose Open, or allow it in
    System Settings > Privacy & Security.
  EOS
end
