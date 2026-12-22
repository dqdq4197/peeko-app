class Softshot < Formula
  desc "Menu bar screen capture, recording and annotation app"
  homepage "https://github.com/dqdq4197/softshot"
  url "https://github.com/dqdq4197/softshot/archive/refs/tags/v0.5.0.tar.gz"
  sha256 "0e8a7a85de939a9cd5a427aa14d8be3114ff13ab81ad8027724ee72f301523fa"
  license "MIT"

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
