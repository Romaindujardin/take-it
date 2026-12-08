cask "take-it" do
  version "1.0.1"
  sha256 "2dbcf9389a85a1d5e4746ce0d18496dc99aac23a5e0679cd59cf73f212be1cfa"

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
