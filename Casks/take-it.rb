cask "take-it" do
  version "1.2.0"
  sha256 "1406e5f4889362d1657a6e2b1534b2b1a2d9c8534b42be2ad22f61ef1d79c242"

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
