<p align="center"><img src="images/icon.png" width="128" alt="Peeko icon"></p>

<h1 align="center">Peeko</h1>

<p align="center">Capture your screen, record it, and polish it right from the Mac menu bar.<br>What you capture stays on this Mac, or in the folder you choose. Peeko doesn’t send it anywhere.</p>

<p align="center"><a href="https://github.com/dqdq4197/peeko/releases/latest">Download</a> · <a href="GUIDE.en.md">User Guide</a> · <a href="CHANGELOG.en.md">What’s New</a> · <a href="https://github.com/dqdq4197/peeko/issues/new/choose">Send Feedback</a> · <a href="README.md">한국어</a></p>

![Polishing a capture in the editor](images/editor.png)

## What you can do

- **Capture.** Take an area, a window, or the full screen. Scroll to capture long pages as one image, and copy text and QR codes straight from the screen.
- **Polish.** Add arrows, numbers, magnifiers, and redactions, and put a background behind it. Adjust the colors of a photo and straighten it. Click text in an image to edit it, and find private info to cover.
- **Record.** After recording, add zooms, enlarge or smooth the pointer, speed up pauses, and join videos. Add your camera, voice, text, and music, and create captions from speech. Save it as a video or GIF.
- **Use it anywhere.** Drag captures straight from their cards, pin them to the screen, and find them by the text inside. Have them appear in the folder you want, and let old ones clean themselves up.
- **Keep editing.** Pick up where you left off, even if you renamed or moved the file. Send an “Editable File” to continue in Peeko on another Mac.
- **Hand it to an AI agent.** Ask an agent such as Claude Code to capture, record, and edit for you. This is off by default. When it’s on, what the agent sees is sent to its AI service.

![Speeding up the pauses in a recording](images/movie.png)

## Install

Requires macOS 14 or later. Peeko is notarized by Apple.

```bash
brew install --cask dqdq4197/tap/peeko
```

If you see an `untrusted` error, run `brew trust --cask dqdq4197/tap/peeko` once and install again. It allows an app from outside the official repository.

Without Homebrew, download the zip from the [latest release](https://github.com/dqdq4197/peeko/releases/latest), unzip it, and move Peeko to your Applications folder. It walks you through screen recording access when you first open it.

### Updating

From 0.24.0, Peeko updates itself. When a new version is out, a dot appears on the menu bar icon. Choose it in the menu to see what’s new and install it.

From 0.23.0 or earlier, update once like this, or replace the app with the latest zip.

```bash
brew update && brew upgrade --cask peeko
```

## Feedback

If something doesn’t work or you’d like something added, open an [issue](https://github.com/dqdq4197/peeko/issues/new/choose). Issues are public, so check for private info before attaching a screenshot.
