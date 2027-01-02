# Peeko User Guide

[Home](README.en.md) · [한국어](GUIDE.md)

## Shortcuts

| Shortcut | Action | URL |
|---|---|---|
| ⌃⇧4 | Capture Area | `peeko://capture-area` |
| None | Capture Area and Edit | `peeko://capture-area-edit` |
| None | Capture Area and Pin | `peeko://capture-area-pin` |
| None | Capture Area and Save (to the desktop) | `peeko://capture-area-save` |
| None | Capture Adjustable Area (aspect ratio, timer, or switch to recording, scrolling, text) | `peeko://capture-adjust` |
| None | Capture Previous Area | `peeko://capture-previous-area` |
| ⌃⇧7 | Capture Window | `peeko://capture-window` |
| ⌃⇧3 | Capture Full Screen | `peeko://capture-fullscreen` |
| ⌃⇧6 | Scrolling Capture | `peeko://scrolling-capture` |
| ⌃⇧2 | Copy Text (OCR) and QR codes | `peeko://capture-text` |
| None | Copy Text Without Line Breaks | `peeko://capture-text-line` |
| ⌃⇧5 | Record Area, or stop recording | `peeko://record-area` |
| None | Record Full Screen | `peeko://record-screen` |
| None | Hide Desktop Icons | `peeko://toggle-desktop-icons` |
| None | Show/Hide Pinned Images | `peeko://toggle-pins` |
| None | Bring Back Last Card | `peeko://restore-last-capture` |
| None | Capture Shelf | `peeko://toggle-shelf` |
| None | Capture History | `peeko://open-history` |
| None | Edit Clipboard Image | `peeko://edit-clipboard` |

These are the defaults for new installs. If you’ve used Peeko 0.30 or earlier, you keep the shortcuts you had (⌃⇧E, ⌃⇧P, and so on). Change or remove them in **Settings… > Shortcuts**. “Use Default” appears next to a shortcut you’ve changed and resets just that one.

Other apps, such as Shortcuts or Raycast, can run Peeko with the URLs above. Peeko asks the first time each action is requested. Turn on “Don’t ask again for this action” before allowing it, and that action runs right away from then on. In **Settings… > General > Automation** you can take back an action you allowed or block all requests from other apps.

In the Shortcuts app you can also pick Peeko’s actions directly, without URLs. Look for Peeko in the list of apps. Open Peeko once after installing to make it appear.

- **Capture Screen:** Choose an area, a window, or the full screen. The image is passed to the next action.
- **Read Text on Screen:** Passes the text and QR codes in the area you select as text.
- **Start Screen Recording, Stop Screen Recording:** Passes the video when recording stops.
- **Open with Peeko:** Opens an image or video from the previous action in an editor window. The original stays as it is.

Peeko asks once before capturing or recording the full screen and before stopping a recording. Turning off “Accept Requests from Other Apps” blocks these actions too.

## First launch

- A guide walks you through screen recording access, shortcuts and your first capture, and opening at login. You can see that first capture up close and style it right away. You can skip any step and see it again in **Settings… > General > Welcome Guide**.
- When you turn on access, a guide sits next to System Settings and shows what to click. Screen recording takes effect after Peeko reopens. Once it’s turned on, the guide shows a Reopen Peeko button. If Peeko isn’t in the Screen & System Audio Recording, Input Monitoring, or Accessibility list, click “Is Peeko missing from the list?” and drag the icon into the list, or add Peeko with the + below the list.
- “Use These Keys” turns off ⇧⌘3, ⇧⌘4, and ⇧⌘5 in macOS and assigns them to Capture Full Screen, Capture Area, and Capture Adjustable Area. Peeko never turns them off without asking. If they can’t be turned off automatically, you’re shown how to do it yourself, and Peeko picks up from there.
- Turning off **Settings… > Shortcuts > Use the macOS Shortcuts** turns the macOS shortcuts that Peeko turned off back on and returns to your previous ones. Deleting the app doesn’t turn them back on, so do this first.
- If another capture app uses the same shortcuts, both may respond. Peeko tells you when a known one is running.

## Selecting an area

- The window under the pointer is highlighted. Drag to select an area, or click to choose the window. With Capture Area (⌃⇧4), clicking captures the window right away.
- Hold ⌘ for guide lines that reach the edges of the screen.
- Hold ⌃ while you release the drag or click a window to copy to the clipboard only. No file or card is made. If you’re still holding ⌃ from the shortcut, release it and press it again. In the adjustable area, hold ⌃ with Return, a double-click, or the Capture button. This doesn’t apply to the full screen or the previous area, which are captured immediately.
- Turn on “Include Pointer” in **Settings… > Capture** to capture the pointer as it was when you pressed the shortcut, unless it was outside the selected area or window. In the editor you can drag it, resize it with its handle or the slider, and delete it with ⌫. Double-click the handle to return to the captured size. The pointer isn’t included in scrolling captures or text recognition.
- In **Settings… > Capture**, choose how windows are captured: the window only, with a shadow on a transparent background, or on your current wallpaper. Hold ⇧ while clicking a window to switch between wallpaper and transparent just that once. Captures that go straight to the editor or a pin show the window only.
- **Capture Area, Then** in the menu opens the editor right away, pins the capture where you took it, or saves it to the desktop. Give the ones you use often a shortcut. No card appears and nothing is copied automatically, but the image stays in Capture History.
- While dragging, hold Space to move the selection or Shift to make it square.
- In the adjustable area (**Capture Adjustable Area**), drag the handles to resize and the inside to move. Arrow keys move it by 1 pt, or 10 pt with Shift. Add ⌥ to resize instead. Press Return or double-click to capture.
- To cancel the timer, click the number or press the same shortcut again.

## Capture cards

Captures stack up as cards in the bottom left corner. Move them to the bottom right in **Settings… > Cards**. They stay clear of the app list in Stage Manager.

| Do this | Result |
|---|---|
| Double-click | Edit (GIFs open) |
| Point at a card | Close, Pin, Edit, Copy, Save, and Copy Text buttons |
| Drag into another app | Hands over the file and closes the card (hold ⌥ when dropping to keep it) |
| Swipe or drag toward the edge of the screen | Closes the card (a short flick works) |
| Swipe down with two fingers | Hides the cards for now |
| Right-click | Full menu |
| Click a card, then Space / Return / Esc | Quick Look / Edit / Close |
| Click a card, then ⌘C / ⌘S / ⌘E / ⌘W | Copy / Save / Edit / Close |

With several displays, cards follow the one you’re using. Pushing a card toward another display still closes it, and dragging it well into that display turns it into a file drag.

Change the position, size, and closing time in **Settings… > Cards**.

### File names and size

Set these in **Settings… > Files**. They apply to new captures.

- Names are made from a prefix, the app name, and the date and time (or a number such as 001). “No Spaces” gives names like `Peeko_20261223_140509.png`.
- “Reduce to 1×” saves Retina captures at the size you saw on screen. The original size isn’t kept. It doesn’t apply to recordings or images pinned right after capture.

### Copying text and QR codes

- ⌃⇧2 keeps line breaks as shown, and **Copy Text Without Line Breaks** in the menu joins the lines into one paragraph. On a card, both are in the right-click menu.
- If a QR code holds a web address, it’s copied and shown to you. It opens only when you click **Open in Browser**.

### Scrolling capture

- Press ⌃⇧6, select the area that scrolls, and scroll as usual. It’s stitched into one image and shown next to the area as it grows. Scrolling up works too, so for a chat you can start at the bottom. Save with Return, Done, or ⌃⇧6, and cancel with Esc. While capturing, Peeko receives Return and Esc, not the app you’re in.
- You can scroll back and forth. If you scroll too fast and the match is lost, Peeko tells you, and scrolling back a little picks it up.
- If you captured too much, scroll back to where it should end and click “End Here”. Everything beyond the current view is trimmed.
- Fixed sidebars and top bars appear only once, and floating buttons only on the last screen.
- “Auto” scrolls smoothly to the end and saves. It goes the way its arrow points, which follows the way you last scrolled. If you start at the very bottom, it goes up by itself. It waits while more messages or posts load, and pauses when the pointer leaves the area. It needs Accessibility access. From macOS 27.3, add Peeko with + in “System & App Protection Override” instead.
- The preview marks where you are when you scroll back, and where to return if the match is lost.
- Past 16,384 px the number in the bar changes color, because some apps show such images scaled down. Near the maximum length (up to 60,000 px, less for wide areas) the remaining length is shown. When it’s full, it saves what it has. Press Esc before then to discard it.
- Images are stitched vertically only.

### Pinned images

Pinned images stay above other windows.

- Drag to move, scroll to change the opacity, and double-click to close. Right-click to copy or edit.
- Point at the image and click the lock to let clicks pass through to the window below. Click the lock in the same place to undo it.
- **Pinned Images** in the menu hides or shows them all, keeping their position, opacity, and click-through. You can also give this a shortcut.

### Recording

- Select an area and a bar appears below it. Set the size, aspect ratio, microphone, computer audio, pointer highlight, and keystrokes, then press Return for a video or ⌥Return for a GIF. Next time, your last area is ready on the display with the pointer.
- With several displays, drag the area to another one. It keeps its size and aspect ratio and shrinks if the display is smaller. An area can’t span two displays. The adjustable area works the same way.
- **Record a single window:** Start recording and click a window. Only that window is followed and recorded.
  - You can move it or cover it with other windows. Sound from other apps is left out, though an app opened during the recording may be heard for the first second or two, and programs without windows may still be heard. Click “To Area” in the bar to record that spot instead.
  - In apps that use macOS tabs, such as Notes and Terminal, switching tabs follows the new tab.
  - If you hide or minimize the window, the last frame is held. If you close it, the recording is saved up to that point. Parts of the window outside the screen aren’t recorded.
- Press Esc during the countdown, in any app, to go back to selecting an area. Press it again to quit.
- To start as soon as you release the area, turn off “Show Options Bar After Selecting an Area” in **Settings… > Recording**.
- **Settings… > Recording** also has the countdown, dimming outside the area, the pointer highlight, and keystrokes. Click the countdown number or press the recording shortcut again to cancel.
- The pointer highlight can appear on clicks or always. Choose from three styles (Glow, Circle, Ring), seven colors, and a size. “Clicks” shows a ripple, and a marker stays while you drag or hold. “Always” stays around the pointer and tightens when you press. A right click ripples twice. Try it in the preview in Settings.
- Choose the frame rate from the gear in the bar or in **Settings… > Recording**: 30 or 60 fps, plus 120 fps on displays of 120 Hz or more.
- Keystrokes are off by default and need Input Monitoring access. If you already turned on Accessibility, that works too. With “All Keys”, everything you type is visible in the video.
- On displays with a notch, the status and time appear beside it while recording. Point at it for pause, stop, start over, and discard. On other displays, a bar you can drag appears below the area. Neither is in the video.
- Choose Auto, Island, or Bar in **Settings… > Recording > Recording Status and Messages**. Messages follow the same setting.
- If the app or your Mac shuts down while recording, the video so far is recovered as a card the next time you open Peeko. The last few seconds may be missing.
- You’re warned when less than 2 GB of storage is left. Below 300 MB, the recording is stopped and saved.
- If you start over or discard a recording, the video so far goes to the Trash.
- **Camera:** Pick a camera from the camera button in the bar and you appear in a corner. iPhone cameras work too. Drag it to any corner and resize it with the handle, even while recording. It’s saved separately, so you can change it later in the editor.

### Version and app info

- **About Peeko** in the menu shows the version, how it was installed, your macOS version, and screen recording access.
- When a new version is out, a dot appears on the menu bar icon. Choose it in the menu to see what’s new and install it. If you’re recording or saving, Peeko waits until that’s done. Open image and video editors come back after the restart, but not their undo history. To check yourself, click “Check Now” in **Settings… > General > Updates**.
- Automatic checks connect to GitHub once a day. They only look for a new version and send nothing about your captures or Mac. You can turn them off in the same place.
- “Copy Info” copies what’s needed to report a problem.

### Editing videos

- Double-click a recording card or a video in Capture History. Drag the blue handles at both ends to trim. To trim at the playhead, press `[` (everything before) or `]` (everything after).
- **Time:** The current time is above the playhead, and the final length is at the bottom right. Drag the time to move the playhead.
- **Cut out the middle:** Click the scissors by the playhead or press `S` to split. Select the clip to remove and press Delete, and the rest closes up. Click the time on the seam, such as “3.0s”, to bring it back.
- **Join videos:** Click the + at the end of the timeline and pick a recent recording, or “Choose File…”. Or drag a video from Finder or a card onto the timeline. A gap opens where you point, and dropping it in the middle of a clip splits the clip. Dropping it on the video adds it at the end.
  - Select a clip and drag it to reorder, or use ⌥← ⌥→. Zooms, text, captions, and sound effects follow their clip. Background music stays where it is.
  - Videos of other sizes are fitted to the first one, with the background filling the rest (black if there’s none). In the clip panel (C), set “Picture” to “Fill” to change this.
  - Removing a clip keeps its original file. If you send an editable file (.peeko), joined videos are included, and the other Mac needs a version of Peeko that supports joining.
- **Speed:** Select a clip and choose 1.5×, 2×, or 4× in the clip panel (C). Voices keep their pitch. Right-click a clip to split, change speed, join, or delete.
- Every cut and change can be undone with ⌘Z and is still there when you reopen the video.
- “Small” reduces the long side to 1920 and “Very Small” to 1280, at 30 fps. Click the quality button to choose the frame rate yourself. For GIFs, pick 10, 15, 20, or 25 fps from the arrow next to `GIF`. GIF recordings and “Convert to GIF” use the same value. You can also mute the video or turn a section into a GIF.
- Export buttons such as quality and save are at the top, and the editing tools are on the right. The upper group shapes the picture: Crop (X), Background (B), Pointer (P). The lower group goes on the timeline: Zoom (Z), Text (T), Annotations (D), Clip (C), Sound (A), Camera (F). A dot marks the tools in use. T adds text right away. Selecting something on the timeline opens its settings in the same place.
- **Undo:** Use the arrows at the top left, or ⌘Z and ⇧⌘Z.
- **Scrubbing:** `L` plays forward, `J` in reverse, and `K` stops. Press again for 2×, 4×, and 8×. Select a clip, zoom, or text and press `/` to loop it.
- **Waveform:** Videos with sound show a waveform under the filmstrip. Low parts are pauses in speech.
- **Time ruler:** Click or drag it to move the playhead, which snaps to cuts and clicks.
  - Point at a track to see that time on the ruler. Rest on the filmstrip to see that frame. The playhead doesn’t move.
  - When you drag a zoom, text, or sound, the ruler shows its start, end, and length. A yellow line appears when it lines up with something.
- **Zoom the timeline:** Click “Zoom” below the +, pinch on the timeline, or press ⌘+ and ⌘−. The saved video doesn’t change.
  - A bar at the bottom shows the visible part. Drag its middle to scroll and its ends to zoom, or swipe sideways on the timeline.
  - Click “Fit” or press ⌘0 to see everything.
- **Collapse tracks:** With more than three tracks, “Collapse” appears below the play button. Only the track you’re working on stays open, so the video gets more room. Point at a thin strip to enlarge it, or click to expand it.
- **Live preview:** Rest the pointer on a caption style or background color to see it on the video. This is off during playback.
- **Arrow keys:** ← → move one frame, or one second with ⇧. ↑ ↓ jump between clicks, cuts, and zooms. ⌥← ⌥→ nudge the selected zoom or sound effect and reorder the selected clip.
- **Crop:** Press X to see the whole original. Drag on the video to draw the part to keep, then adjust its edges or move it. Hold ⇧ for a square. Set the aspect ratio and size in the panel. Press Return or double-click inside to finish. The original stays, so you can change it anytime or reset it with ↺.
- **Background and padding:** Press B for the same panel as in the image editor. The window widens so the video doesn’t shrink. Padding keeps the video at its original pixels. If the aspect ratio makes the result very large, its long side is limited to 4096, or to the size of the original if that’s larger. “Blurred Video” and “Color from Video” are made from one frame in the middle.
- **Aspect ratio:** Choose 9:16 or 1:1 in the background panel and the video fills the frame, following your clicks. Drag the video to position it yourself, or choose “Fit” to show everything. No background is needed.
- **Pointer:** Press P to change the recorded pointer: size (1–3×), Smooth Motion (evens out shaky movement but always lands where you really clicked), hiding when still, and when, how, and in what color and size it’s highlighted. “Recommended Look” is 1.6× with smoothing at 50. You can also drag the pointer in the video to resize it, and double-click it to go back to the recorded size. While you hold the smoothing slider, the original path is a dotted red line and the new one is blue. Older recordings and videos from other apps have no separate pointer to change.
- **Speed up pauses:** When a video opens, Peeko looks for places where picture and sound are still for more than 2 seconds and suggests speeding them up. Point at the suggestion to see where they are, and click it to play them at 4×. Places where the pointer moves or someone speaks are left out. Change the speed like any clip, or undo with ⌘Z. It all happens on this Mac. Videos over an hour aren’t checked.
- **Sound:** Press A for video sound, voice, music, and sound effects, one per row. Click the arrow for more settings. Computer audio and the microphone have separate levels (0–200%). Click an icon to mute one, or press M to mute everything. GIFs have no sound.
- **Music:** Drop a music file (MP3, M4A, WAV, and so on) onto the window, or click “Add” in the Music row.
  - Drag it to change where it starts, and drag its ends to shorten it. Press Delete to remove it. Right-click to change it, loop it, or lower it during speech.
  - Songs shorter than the video loop, and music fades out at the end. It gets quieter while someone is speaking. The waveform shows what you’ll hear.
  - Files shorter than 10 seconds become sound effects. Right-click to switch between music and sound effect.
  - A video can have one song, and dropping another replaces it. Peeko keeps a copy, so you can move or delete the file. Copy-protected songs, such as downloads from subscription apps, can’t be added.
- **Sound effects:** Click “Add” in the Sound Effects row for 119 built-in sounds. Sounds that suit the click, zoom, or text near the playhead come first, and the rest are grouped by category. Search by name, or star the ones you like.
  - Click a sound to hear it with the scene. Click + or double-click to add it, or drag it to the timeline. If there’s a click or zoom nearby, the sound lands right on it. Choose your own with “My File…”.
  - “Add to All Moments” places matching sounds on every click, zoom, and text.
  - Add as many as you like, even overlapping. They snap to clicks and the playhead. Hold ⌥ while dragging to add another.
  - Click one to listen, and press Delete to remove it. Each sound has its own volume, pitch, fade in, and fade out, and “Replace Sound” swaps it without moving it. The level in the panel applies to all of them.
  - They belong to their scene. They still play there after you trim or speed up earlier parts, and they go and come back with the scene.
  - The built-in sounds come from SFX Kit, which is free for anyone to use (CC0), so you can use them in your videos. No network is needed.
- **Text:** Press T and type. `⌘C` or `cmd+C` turns into keys, and “Keys” adds arrow keys. Drag to move and drag a corner to resize. Set when it appears with the pink item on the timeline, and reuse it elsewhere with ⌘C and ⌘V. It stays in place when the view zooms in.
  - Choose “Bubble” to attach it to where you clicked at that moment. Drag the box away and a thin line connects them. Drag the pink dot to point somewhere else.
  - “Number Every Click” numbers your clicks in order. Type a note and press Tab for the next one.
- **Annotations:** Press D and drag on the video to add an arrow. Switch to Box, Highlight, or Redact in the panel. Click one to select it, then drag it or its ends and corners. Hold ⇧ to keep it straight, and press Delete to remove it.
  - Arrows, boxes, and highlights show for 2.5 seconds. Redactions cover from start to end. Change this with the teal item on the timeline.
  - Redact with Pixelate, Blur, or Solid. Use Solid for anything that must never be seen, such as passwords.
  - When the screen scrolls up or down, annotations move with the content. While a window covers it or the screen changes, they can’t follow, and that part of the timeline is striped. Check those parts before saving. Sideways scrolling and moved windows aren’t followed.
  - **Find Private Info:** In Redact, this reads the whole video and covers emails, phone numbers, card numbers, account numbers, ID numbers, and secret keys. The video is read only on this Mac. You can keep editing while it searches, and saving waits until it’s done.
  - Scenes with something found are listed on the right. “Review All” steps through them. Scenes that were hard to read are marked “Check” and come first.
  - Click a redaction to remove that text from the whole video. Redact it again under “Not redacted”, or turn whole types on and off. One ⌘Z undoes everything.
  - Names and addresses aren’t detected, and small or blurry text can be missed. Review the video before saving, and drag over anything that was missed.
- **Captions:** In the text panel, open “Captions” and click “Create Captions from Speech” to transcribe the recorded voice or a voiceover.
  - The styles are Default, Flow, and Highlight. Drag captions on the video to the top, center, or bottom.
  - Click a line to edit it. ⏎ splits it, and ⌫ at the start merges it with the line above. Words with a dotted underline were unclear. Click one to choose another word or listen again. Other words can be wrong too, so check names.
  - Burn them into the video, or save an SRT file for YouTube and similar sites. Saving SRT, the spoken language, and transcribing again are in the ⋯ menu at the top of the panel.
  - The audio never leaves this Mac. macOS may download dictation data the first time you use a language. macOS 14 and 15 ask for speech recognition access.
- **Voiceover:** Press V to record after a count of three while the video plays. To fix a mistake, put the playhead just before it and press V again. You hear the last 2 seconds, and only the part you record is replaced. Music gets quieter while you speak. “Enhance”, which reduces noise and evens out your voice, can be turned off in the sound panel, and the original recording is kept. Click the question mark beside it to compare before and after.
- **Freeze frame:** Press H to hold the current frame. While recording a voiceover, H freezes only the picture, and pressing it again resumes. Drag its end on the timeline to change the length.
- **Camera:** Videos recorded with the camera have a Camera tool (F). Change its position, size, and shape, or remove it. On the timeline, choose when it fills the screen or is hidden. It shrinks when the view zooms in.
- **Zoom:** Turn on “Use Zoom in Video” in the zoom panel (Z) and the view moves in where you clicked, then back out. Yellow dots on the timeline are clicks, and the purple items below are zooms.
  - Drag them to move, drag their ends to change the length, and click an empty spot to add one. Press Delete to remove the selected one.
  - With a zoom selected, drag the video to choose the focus, and pinch to change the scale. Pinching where there’s no zoom adds one.
  - Older recordings and videos from other apps have no click data, so add zooms yourself.
- The original is kept, and saving makes a new file.
- **Sharing:** The share button offers “Finished Version”, a video anyone can watch, and “Editable File”, described [below](#editable-files).
- **Keep editing a finished video:** Open a video you saved and the edits from that time are there. Changing it doesn’t affect the original’s edits or other finished videos, and saving makes a new file.
  - To open it as a plain video, choose “Open Finished Version” from the File menu, or from the menus in the shelf and history. “Keep Editing” in the same place goes back.
  - If the original is missing, it opens as a plain video. If you moved the original, choose it with “Find Original…”. It’s recognized by its contents even if renamed.
  - Videos saved before this feature existed don’t record which original they came from, so they open as plain videos.

### Image editor

- Right-click an image in Finder and choose **Open With > Peeko**. PNG, JPEG, HEIC, TIFF, WebP, AVIF, and BMP open here, and MOV, MP4, and M4V open in the video editor. Up to 10 files open at once. Saving makes a new file and keeps the original.
- Reopen files from **File > Open Recent** or the menu bar menu, and clear the list with “Clear Menu”. Captures are in Capture History.
- While typing, ⌘Z undoes your typing. ⌘C copies the selected text, or the image if no text is selected.
- **Edit Clipboard Image** in the menu opens a copied image, including an image file copied in Finder.
- Drag an empty part of the toolbar to move the window. Its position and size are remembered.
- ⌘P prints what you see. Large images are fitted to the page, and long scrolling captures are split between lines of text.
- Tools are at the top. The bar at the bottom shows only the options for the current tool or selection. Colors and thickness are remembered for each tool.
- Choose a background (B) in the right panel: gradients, solid colors, a color from the image, the blurred image, your current wallpaper, or your own photo. You can drop a photo onto the panel.
- Adjust (E) has brightness, contrast, color, temperature, and sharpness. “Auto Adjust” sets the sliders to suit the photo. The original is kept, and the colors of your annotations don’t change. Hold `\` to see the original.
- Rest the pointer on a look or background to preview it.
- Pick other colors in the popover: drag in the square and strip, enter a code (#3B82F6), or use the eyedropper. Your last 7 colors are kept. Save up to 20 in “My Colors” with +, and remove one with − or a right-click.
- Drag anywhere on a slider’s row to change it, and double-click to reset it.
- Peeko follows your Mac’s language and appears in English or Korean. To use the other one, choose it in **Settings… > General > Language**, then click **Reopen Now**. If you’re recording or saving, Peeko waits until that’s done, and your open editors come back as they were.
- Choose System, Light, or Dark in **Settings… > General > Theme**. This applies to Peeko’s windows. Capture cards always match your Mac.
- From macOS 26, floating bars use Liquid Glass. On earlier versions, or with Reduce Transparency on, they’re solid and dark.
- Choose an aspect ratio (1:1, 4:3, 3:2, 16:9, 9:16) and one of 9 positions. “Center Content” evens out the empty space on all four sides.
- Save a background you like to “My Presets”, and have it applied to new images automatically. Background photos are saved in project files.
- Combine images by dropping them on the canvas, pasting with ⌘V, or pressing I. Drop one at an edge to attach it there, or inside to place it on top. You can still move and resize it.
- If you crop and then attach an image, the cropped part doesn’t come back. Use Undo to get it back. Project files keep the original.
- The arrow next to the save button has the format (PNG, JPEG, HEIC), quality, size, and estimated file size. Your choice also applies to later saves (⌘S) and sharing. Copy and Pin to Screen always use a full-size PNG.
- The share button sends an image without saving it first. AirDrop, Messages, and Mail are one click away, and other apps are under “More”. You can change the format and size there, or drag the preview into another app. If the other person needs to keep editing, choose “Editable File”. Images you send stay in Capture History.
- Tool shortcuts: V Select, A Arrow, L Line, P Pen, R Rectangle, O Ellipse, T Text, N Number, H Highlighter, M Pixelate, S Spotlight, C Crop, I Add Image, B Background, E Adjust. `[` and `]` change the thickness.
- Pinch or hold ⌘ and scroll to zoom. ⌘+, ⌘−, ⌘0 (zoom to fit), and ⌘1 (actual size) work too. Scroll, or hold Space and drag, to move around.
- To crop, drag the corners and edges and press Return or double-click inside. Esc cancels. You can reopen the crop and change it later.
- To straighten a photo, drag or scroll the dial in Crop (C), up to 45 degrees. “Straighten” finds the horizon or a straight line for you. The image is enlarged slightly to avoid empty corners, and annotations follow. Double-click the dial for 0°.
- To rotate or flip, use the buttons in the crop bar. ⌘R (right) and ⌘L (left) work anytime. Annotations follow, and text and numbers stay upright. To rotate a single added image, right-click it. Canceling the crop also undoes any rotation made during it.
- Duplicate an annotation with ⌘D or by dragging with ⌥.
- Select annotations, press ⌘C, and press ⌘V in another image’s editor to place them in the same spot. Numbers continue from that image, and annotations are moved or reduced to fit. The whole image is copied too, so other apps receive an image. To paste as an image in the editor, press ⇧⌘V. Copied annotations are gone once you quit Peeko or copy something else.
- With the Select tool, drag over an empty spot to select everything the box touches. ⇧-click adds or removes one, and ⌘A selects all. Move, duplicate, delete, or recolor them together. One Undo reverses it and keeps the selection.
- Align selected annotations with the align button. With three or more, you can also space them evenly. What their tails point at doesn’t move.
- Right-click an annotation for order, align, copy, duplicate, and delete. ⌘] brings it forward and ⌘[ sends it backward. Add ⌥ for front or back. Added images and pixelated areas are always below other annotations, so they’re ordered among themselves.
- With mixed selections, color applies to annotations that have one, and thickness to lines and shapes. Added images are selected only when fully inside the box.
- Arrows can be straight, curved, double-headed, or tapered. Drag the middle handle to bend a curved one.
- Rectangles and ellipses can be outlined, dashed, translucent, or filled. Text below a translucent fill stays readable. Rectangles can have square or rounded corners.
- Use the line button left of the thickness for dashed lines and arrows. It’s remembered for each tool. Tapered arrows and filled shapes can’t be dashed.
- Text comes in six styles: Text Only, Outlined, Box, Translucent Box, Highlighted, and Keys. In Keys, `⌘⇧4 Capture` or `cmd+C` turns only the shortcut into keys, and `Enter` alone becomes a single key.
- Click with the text tool for text that grows as you type, or drag to set a width where it wraps.
- Click `Aa` for the font (Default, Rounded, Mono, Serif), weight, alignment, and size (12–96 pt, or 8–200 pt if you type it). `[` and `]` change the size step by step.
- Return finishes text and ⇧Return adds a line. With the text tool you can drag text to move it and double-click to edit it. Drag a corner to change the size, or a side to change where it wraps. Double-click a side handle to fit the width to the text.
- You can edit text that’s part of the image. With the text tool (T), point at it to see an outline, and click to edit it in a similar font, size, and color. Hold ⌥ and click to write new text on top instead. Leave it empty to erase the text, and delete your edit to bring the original back.
- That text is read automatically and can be wrong, so check the whole line. The font is the closest match, and on photos the erased area may show. Project files keep the original.
- Enlarge small text or buttons with the magnifier. Choose Spotlight (S), click Magnifier in the bottom bar, and drag. Drag sideways for a wide one, or hold ⇧ for a circle.
- Move the magnifier to enlarge what’s under it. Set the magnification from 1.5× to 4× in the bar or with `[` and `]`. Redacted areas stay hidden inside it.
- The highlighter follows lines of text when you drag over them. Hold ⌘ to draw a box.
- Redact with Pixelate, Blur, or Black Out. Pixelate and Blur keep only the average color of each block. Use Black Out for important details such as passwords.
- Find Private Info (⇧M) looks for emails, phone numbers, card numbers, account numbers (IBAN), Korean resident registration numbers and ID numbers from other countries, and secret keys in well-known formats (API keys and tokens), and marks them with dotted lines. Click a spot, or its type in the bottom bar, to leave it out, and press Return to cover the rest in black. One ⌘Z undoes everything.
- Text is read only on this Mac, and what’s found isn’t stored. Small or blurry text, handwriting, numbers split across two lines, names, and addresses can be missed, so check before sending. Text you typed in the editor isn’t searched.
- Annotations also show on the padding and background. Parts beyond the background appear faded and aren’t saved.
- The pen can be Even, Brush, or Marker. Brush is thicker when you draw slowly and thinner when you draw fast. Marker is wide and translucent, and shows on dark screens too.
- Draw a line, arrow, rectangle, or circle with the pen and hold still before letting go to straighten it. Keep dragging to resize it. Undo returns to what you drew.
- New annotations stay selected, so you can move, resize, and restyle them right away. The style carries over to the next one. The pen and freehand highlighter don’t select, so you can keep drawing.
- With any tool, click another annotation to select it and drag a selected one to move it. Dragging over an unselected one draws a new one. Double-click text to edit it. Click an empty spot or press Esc to deselect.
- Click the outline of a hollow rectangle or circle to select it. With the Select tool, clicking inside works too, and you can drag right away.
- Select a number and drag the handle at its lower right to pull out a tail that points where you want. Move the handle back or double-click it to remove the tail. The white outline makes it clear on dark screens.
- Drag the body of an annotation with a tail to move only the body. Drag the tail to move all of it.
- Box and Translucent Box text can have a tail too, like a speech bubble. Drag the blue dot below the box. It keeps pointing at the same place when you edit or resize the text.
- The text tool grabs only text, and the number tool only numbers, so you can place new ones on top of other annotations.
- Annotations snap to the edges and centers of others and the image. Hold ⌘ to stop snapping.
- Shift keeps lines at 45-degree steps and boxes square. Arrow keys move by 1 pt, or 10 pt with Shift.
- Reopen a saved image from Capture History or its card to keep editing its annotations, even if you renamed or moved it. You can also save a separate `.peeko` project with ⌘⇧S or from the arrow next to the save button. Rotated or flipped projects don’t open in Peeko 0.16.0 or earlier.
- Project files and `~/Library/Application Support/Peeko/projects` contain the originals from before redacting. Send the “Finished Version” to anyone who shouldn’t see them.
- If the app or your Mac shuts down before you save, you can pick up where you left off.

Captures are saved in the **default folder**, `~/Library/Application Support/Peeko/media`. To keep them elsewhere, choose a [library folder](#library-and-storage).

For videos, the picture without the pointer and the pointer’s movement are kept in `~/Library/Application Support/Peeko/originals`, so you can change the pointer later. They go to the Trash with the video when you delete it in Capture History. Turn off “Keep Pointer and Camera Editable After Recording” in **Settings… > Recording** to stop making them. On large screens this folder can grow quickly while recording (up to 8 GB a minute if the screen never stops changing) and is reduced in the background afterward. If free space drops below 20 GB, the rest is recorded in a smaller format. If the Mac has no ProRes encoder or less than 40 GB is free, it’s kept at 30 fps.

## Capture shelf

- **Capture Shelf** in the menu, or a shortcut you give it, brings up your last 12 captures along the bottom of the screen. The newest is selected, so just press Return to copy it and close.
- Move with ← and →. Hold ⇧ or ⌘ and click to select several, or press ⌘A for all.
- Drag the selection into another app. The shelf steps aside while you drag and closes when you drop. Hold ⌥ when dropping to keep it.
- Space opens Quick Look, and a double-click edits. Esc, the shelf shortcut, or a click elsewhere closes it.
- To move several one by one, click the pin to **keep it open**. It stays after copying or dropping, and dropped images get a check mark. Drag it by the bottom row, and close it with × or Esc.
- Captures can’t be deleted from the shelf. Open Capture History to find and organize them.

## Capture history

- Videos you made by editing are marked “Finished Version”, and their originals “Original”. Right-click and choose “Show Original” or “Show Finished Version” to find the other one.
- Captures are shown by date in their real proportions. Change the thumbnail size with the slider, ⌘+ and ⌘-, or a pinch.
- Click to select. ⌘-click, ⇧-click, or drag from an empty spot to select several. Move with the arrow keys, and extend with ⇧.
- Space opens Quick Look, and the arrow keys move to the next capture while it’s open.
- ⌘F searches text in images and file names. With several words, only captures with all of them appear, and matching lines are highlighted.
- Text is read only on this Mac, while the Capture History window is open. It’s kept in `text-index.plist` next to the captures folder and is removed the next time you open the window after deleting a capture. Videos and GIFs are found by file name only.
- Drag the selection into another app. With two or more selected, Copy, Show as Card, Share, and Trash appear at the bottom.
- Return or a double-click edits, ⌘C copies, and ⌘⌫ moves to the Trash. Until you close the window, ⌘Z brings them back.

## Library and storage

Choose where captures are kept and see how much space they use in **Settings… > Files**.

- **Library:** Click “Change…” or drop a folder, and captures and recordings appear in that folder right away without saving. Folders in iCloud Drive or on an external disk work too.
  - You’re asked whether to move existing captures. When moving to another disk, whole files are compared, and the old ones are removed only if they match.
  - Other files in the folder aren’t touched. Capture History shows only what Peeko made.
  - If the disk is disconnected or the folder can’t be found, captures go to the default folder and are moved once it’s back.
  - To go back, choose “Go Back to Default Folder”.
- **Storage:** Shows how much videos, images, and originals use. Originals are needed to change redactions and crops later.
- **Clean Up Old Captures:** Choose 30 days, 90 days, or 1 year. Captures you never saved and haven’t changed in that time are moved to the Trash. Saved captures, finished versions, their originals, and GIFs are kept, and so are older videos whose history isn’t certain. It’s off by default, and you’re told how many will be moved before you turn it on. Pinned captures and ones you’re editing are left alone.

## Editable files

Choose “Editable File” from the share button, or press ⇧⌘S, to make a `.peeko` file. Arrows, redactions, and for videos the captions, zooms, music, and voice are all in one file that opens in Peeko on another Mac with everything still editable.

- **It includes the originals of anything you redacted or cut.** Send it only to people you trust. For everyone else, send the “Finished Version”.
- `.peeko` files of videos open in 0.23.0 or later. They include the original, so they can be larger than the finished video.

## AI agents

Let AI agents that use MCP, such as Claude Code, capture, record, and edit with Peeko. This is off by default.

1. In Settings, open “AI Agents” and turn on “Let Agents Capture, Record, and Edit”.
2. Under “My Agents”, click “Connect” next to your agent and follow the steps. A green dot appears when it’s connected.
3. Tell the agent what to do. The first time, Peeko asks whether to allow it.
   - “Capture this window and number the steps”
   - “Speed up the pauses in this recording and zoom in where I clicked”
   - “Create captions from the speech and save it”

- **You edit together.** Changes appear in the open editor as they happen, and one ⌘Z undoes what the agent did in one step.
- **You’re told every time it captures.** Recording starts after a count of three, and Esc cancels it. Recordings started by an agent never include the microphone, camera, or keystrokes.
- **Only agents you allow can use it.** They’re identified by their developer’s signature. Agents without one, such as Gemini CLI, appear as “Unverified app”. Allow them only if you asked for the work and the location is right. You can block one anytime from its ⋯ menu under “My Agents”.
- **What the agent sees is sent to its AI service.** Close anything private first. To stop, turn off the switch at the top.
- Agents can edit joined videos, but joining and reordering videos is up to you.
