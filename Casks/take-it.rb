cask "take-it" do
  version "1.1.0"
  sha256 "a47833e2bcb13c10ce7716679fe918eef08d035fdba3f66bd74e6add7ee98195"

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
