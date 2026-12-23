class Softshot < Formula
  desc "Menu bar screen capture, recording and annotation app"
  homepage "https://github.com/dqdq4197/peeko"
  url "https://github.com/dqdq4197/peeko/archive/refs/tags/v0.5.0.tar.gz"
  sha256 "6851c619ec058079853b2e3963858adcb0ec869ec8ab93c089a6995312fc9975"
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
