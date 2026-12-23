class Peeko < Formula
  desc "Menu bar screen capture, recording and annotation app"
  homepage "https://github.com/dqdq4197/peeko"
  url "https://github.com/dqdq4197/peeko/archive/refs/tags/v0.12.0.tar.gz"
  sha256 "91e62942c8d4e3f38b16b8bf8e6f0cf1da04c2e33b3494e47227fcc32260dfcd"
  license "MIT"

  depends_on macos: :sonoma
  uses_from_macos "swift" => :build

  def install
    # Homebrew already sandboxes the build, and sandboxes cannot be nested.
    ENV["SIGN_ID"] = "-"
    system "./build.sh", "--disable-sandbox"
    prefix.install "build/Peeko.app"
    (bin/"peeko").write <<~SH
      #!/bin/bash
      exec /usr/bin/open "#{opt_prefix}/Peeko.app" "$@"
    SH
  end

  def caveats
    <<~EOS
      Run `peeko` to open the app, then allow Peeko in
      System Settings > Privacy & Security > Screen Recording and reopen it.
      You may need to allow it again after each upgrade.
    EOS
  end

  test do
    system "/usr/bin/codesign", "--verify", "--strict", prefix/"Peeko.app"
    system prefix/"Peeko.app/Contents/MacOS/Peeko", "--self-test", testpath/"out"
  end
end
