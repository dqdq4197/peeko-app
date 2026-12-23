class Peeko < Formula
  desc "Menu bar screen capture, recording and annotation app"
  homepage "https://github.com/dqdq4197/peeko"
  url "https://github.com/dqdq4197/peeko/archive/refs/tags/v0.6.1.tar.gz"
  sha256 "7510e1378288ba2cf089333b221a80546d8a2205acc8585132137f8c97583aec"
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
