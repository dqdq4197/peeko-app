class Softshot < Formula
  desc "Menu bar screen capture, recording and annotation app"
  homepage "https://github.com/dqdq4197/softshot"
  url "https://github.com/dqdq4197/softshot/archive/refs/tags/v0.3.0.tar.gz"
  sha256 "865c58c9bc5195eb48b258dd94f3f2a0d1abcaa6fa3775cab3a5453bc05b2af8"

  depends_on macos: :sonoma
  uses_from_macos "swift" => :build

  def install
    # Homebrew already sandboxes the build, and sandboxes cannot be nested.
    ENV["SIGN_ID"] = "-"
    system "./build.sh", "--disable-sandbox"
    prefix.install "build/Softshot.app"
    (bin/"softshot").write <<~SH
      #!/bin/bash
      exec /usr/bin/open "#{opt_prefix}/Softshot.app" "$@"
    SH
  end

  def caveats
    <<~EOS
      Run `softshot` to open the app, then allow Softshot in
      System Settings > Privacy & Security > Screen Recording and reopen it.
      You may need to allow it again after each upgrade.
    EOS
  end

  test do
    system "/usr/bin/codesign", "--verify", "--strict", prefix/"Softshot.app"
    system prefix/"Softshot.app/Contents/MacOS/Softshot", "--self-test", testpath/"out"
  end
end
