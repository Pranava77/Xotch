<p align="center">
  <img src="docs/images/icon.png" width="104" alt="Xotch's icon: the top of a screen with the notch, a dot and a sound wave lit in its ears, on a dark rounded square">
</p>

<h1 align="center">Xotch</h1>

<p align="center">
  <strong>The notch that does the work.</strong><br>
  An AI that acts with your permission, dictation that never leaves your Mac, and your whole day, one hover away.
</p>

<p align="center">
  Made by<br>
  <a href="https://www.webfixus.com"><img src="docs/images/webfixus.png" width="180" alt="Webfixus"></a>
</p>

<p align="center">
  <a href="#get-the-beta"><strong>Download the beta</strong></a>
  &nbsp;·&nbsp;
  <a href="#every-feature">Every feature</a>
  &nbsp;·&nbsp;
  <a href="https://pranava77.github.io/Xotch/">Website and comparison</a>
  &nbsp;·&nbsp;
  <a href="docs/GUIDE.md">User guide</a>
  &nbsp;·&nbsp;
  <a href="docs/ENGINEERING.md">Engineering</a>
</p>

<p align="center">
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-111111?style=flat-square">
  <img alt="Native Swift" src="https://img.shields.io/badge/native-Swift%20%2F%20SwiftUI-111111?style=flat-square">
  <img alt="No tracking" src="https://img.shields.io/badge/tracking-none-30C26A?style=flat-square">
  <img alt="Public beta" src="https://img.shields.io/badge/status-public%20beta-FF9F0A?style=flat-square">
</p>

<p align="center">
  <img src="docs/images/hero.jpg" alt="Xotch open at the top of a Mac screen: Home with the time, the weather and a page mascot, today's meetings with a Join button and to-dos, the song playing, a focus timer, Claude Code, switches and favourite apps">
</p>

## In one minute

- **What it is.** A native macOS app that turns the MacBook's notch, or a drawn one on any display, into a control surface for the things people do fifty times a day.
- **Who it's for.** Knowledge workers and developers who live on a laptop and want AI, capture and focus tools without another window, tab or subscription.
- **Why now.** Assistants are moving from answering to acting. Xotch puts that at the top of the screen, and makes every action visible and approved first.
- **What's different.** Of the eight notch apps compared, the only one with an AI chat, and the AI can act on your day, changing things only after you click Allow. Push-to-talk dictation into any app runs on the Mac, more than 150 times faster than real time. And a character keeps you company. The full comparison is on [the website](https://pranava77.github.io/Xotch/#compare).
- **Where it stands.** A working public beta: every claim below is measured or tested in this repository.

## What it does

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>Ask, and it acts</h3>
      <p>Chat with Claude, GPT, Gemini or a local model through Ollama or LM Studio, from any app with <kbd>⌘⇧Space</kbd>. The AI can check your calendar, to-dos and timer, and add a to-do, start a focus session, write a note or add an event. <b>Nothing changes until you click Allow</b>, and most actions can be undone from the card.</p>
    </td>
    <td width="50%"><img src="docs/images/ai-tools.jpg" alt="The AI planning an afternoon: it checked the calendar, added a to-do, and is waiting for Allow on a focus timer and a calendar event"></td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Talk instead of typing</h3>
      <p>Hold <kbd>Fn</kbd> anywhere, speak, let go: the words appear where you're typing, tidied up. Speech becomes text <b>on the Mac</b> with Cactus's Whistle model, five seconds of speech in about 30 ms. Your voice is never saved or sent.</p>
    </td>
    <td><img src="docs/images/module-dictation.jpg" alt="Dictation listening: a red stop button and the sentence heard so far"></td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Run your day</h3>
      <p>Home shows your next meetings with a Join button and today's to-dos beside the time and the weather, then what's playing, a focus timer, what Claude Code is doing, a few switches and your favourite apps. Tick off a to-do or type a new one right there. Calendar, clipboard history, a file shelf, screenshots and screen recording are one tab away. While the notch is closed, the ears beside the camera take turns showing what's live.</p>
    </td>
    <td><img src="docs/images/module-todos.jpg" alt="Today's to-dos in the open notch"></td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Pass files to your PC</h3>
      <p>Drop files on the notch and send them to a Windows PC running <a href="https://github.com/Pranava77/WinNotch">WinNotch</a>, or get files back from it. They go straight between the two over your own network, encrypted, with no cloud and no account. What the PC sends lands in Downloads and on the Shelf.</p>
    </td>
    <td><img src="docs/images/module-shelf.jpg" alt="The Shelf in the open notch, with three files waiting"></td>
  </tr>
  <tr>
    <td colspan="2" valign="top">
      <h3>Use one mouse and keyboard for both</h3>
      <p>Push the pointer past the side of your Mac's screen and it carries on, on the PC, with the keyboard following it. <kbd>⌘</kbd> works as Ctrl. Push it back, or press <kbd>⌥⌘Esc</kbd>, to return. It is off until you turn it on in both apps, and needs WinNotch 1.6 on the PC. <a href="docs/GUIDE.md#this-macs-mouse-and-keyboard-on-the-pc">How to set it up</a>.</p>
    </td>
  </tr>
  <tr>
    <td valign="top">
      <h3>Make it yours</h3>
      <p>A page mascot watches your pointer from the ear and from Home, and reacts when you click it. Pick from twelve characters, put a mirror on Home for a look before a call, and choose which modules appear.</p>
    </td>
    <td><img src="docs/images/ears-mascot.jpg" alt="A small mascot in the ear beside the notch"></td>
  </tr>
</table>

## Every feature

Xotch has fifteen modules. You can reorder them or hide the ones you don't use. The [user guide](docs/GUIDE.md) explains each one in full.

### AI and voice

| Feature | What you get |
|---|---|
| **AI chat** | Claude, GPT, Gemini, Groq, OpenRouter, or a model on your Mac through Ollama or LM Studio. <kbd>⌘⇧Space</kbd> opens it from any app |
| **Answers** | Formatted replies with tables and coloured code. Copy one, retry it, ask for it shorter or longer, or pick a suggested follow-up |
| **Ask about your screen** | <kbd>⌘⇧↩</kbd> attaches the screen you're looking at. The screenshot is never saved |
| **Contexts** | Background the AI keeps in mind, such as a resume or project notes. Paste it, or import a PDF, text or Markdown file |
| **Actions** | 20 tools for to-dos, calendar, reminders, timers, notes, music, clipboard, screenshots, system stats and Claude Code. Changes wait for **Allow**, and most have **Undo** |
| **Slash commands** | `/todo`, `/timer 25m`, `/focus`, `/break`, `/note`, `/play`, `/pause`, `/next` and `/clear` run at once, without the AI |
| **Dictation** | Hold <kbd>Fn</kbd> and talk, or double-tap it for hands-free. Seven languages, your own word list, automatic tidying, and optional polish by your AI |

### Your day

| Feature | What you get |
|---|---|
| **Home** | The time and the weather, your next meetings and to-dos, music or the focus timer, Claude Code, switches for the microphone, staying awake, speakers and a screenshot, your favourite apps, plus the mascot and a camera mirror |
| **To-dos** | Today, tomorrow and someday. Unfinished ones carry over to the next day |
| **Calendar** | The next seven days, one-click Join for Zoom, Meet and Teams, and reminders you can tick off |
| **Timers** | 25-minute focus sessions with short and long breaks, countdowns you set by dragging a ruler, and a stopwatch with laps |
| **Notes** | Notes that save as you type, and a scratchpad whose first line can sit beside the notch |
| **Now Playing** | Artwork, controls, a scrubber and volume for Music, Spotify, a browser or any other app playing audio |

### Files, captures and your Mac

| Feature | What you get |
|---|---|
| **Shelf** | Drop files on the notch, then drag them out, AirDrop them or send them to your PC |
| **Files to and from a Windows PC** | Pair once with [WinNotch](https://github.com/Pranava77/WinNotch), then send files and folders both ways over your own network |
| **One clipboard for the Mac and the PC** | Copy text on one and paste it on the other. Needs WinNotch 1.8, and is off until you turn it on in both apps. [Set it up](docs/GUIDE.md#one-clipboard-for-the-mac-and-the-pc) |
| **Photos from your phone** | Scan a code in the Shelf and pick what to send. Android or iPhone, with no app to install |
| **Your Mac's mouse and keyboard on the PC** | Push the pointer past the side of the screen and it carries on, on the PC. Off until you turn it on in both apps. [Set it up](docs/GUIDE.md#this-macs-mouse-and-keyboard-on-the-pc) |
| **Clipboard** | The last 200 texts, links, images and files you copied, searchable, with pins. Password managers are skipped |
| **Screenshots** | An area, a window or the whole screen, with an optional 5-second timer. The ones you take with ⌘⇧3, ⌘⇧4 and ⌘⇧5 appear too |
| **Screen recording** | An area, a window or the screen, with system audio, your microphone and visible clicks if you want them |
| **Controls** | Switch speakers, set a volume for each app, mute the microphone everywhere with <kbd>⌃⌥⇧M</kbd>, and keep the Mac awake |
| **Favourites** | Your apps, files and folders, one click away |
| **System** | CPU, memory, network, disk, and battery health and cycles |
| **Claude Code** | Tokens today, your streak, a 7-day chart, and whether each session is working, needs you or is done |

### Around the notch

| Feature | What you get |
|---|---|
| **Live ears** | Music, timers, dictation, Claude Code, recordings and file transfers show beside the camera and take turns. Download progress, to-dos left and your scratchpad can join them |
| **Open what you downloaded** | A finished download has an **Open** button beside the notch for ten seconds |
| **Microphone and camera dots** | Orange while an app listens, red while you're muted, green while a camera is on |
| **Weather** | The temperature in the open notch, for the city you choose. Off until you turn it on |
| **Volume and brightness** | Scroll on the closed notch for volume, or let the notch replace macOS's volume and brightness popups |
| **Command palette** | <kbd>⌘K</kbd> in the open notch: start a timer, take a screenshot, control music, switch module, find something you copied, or add a to-do |
| **Mascot** | Twelve characters that watch your pointer and react when you click them |
| **Mirror** | The camera, on Home, only after you click Mirror |
| **Sound and touch** | Haptic feedback, optional arcade sounds, and a celebration when a focus session ends |
| **Every display** | A display without a notch gets one drawn. Choose all displays or one, and open on hover or click |
| **Out of the way** | Hides while an app is full screen, and can ask macOS to leave it out of screen sharing |
| **Updates** | New versions install themselves from GitHub. With that off, press **Check Now** on the **Updates** page in Settings, then **Restart and Update**. The open notch shows an **Update** button when one is ready |

## Why Xotch

| | Xotch | The rest of the category (checked 6 October 2026) |
|---|---|---|
| AI assistant | **Chat with Claude, GPT, Gemini or a local model**, which reads and **changes your to-dos, timer, notes and calendar after you click Allow** | No AI chat. Notchy, Crest and Droppy approve or follow coding agents; Droppy has AI image tools |
| Voice | **Hold Fn and talk; the text lands in whatever app you're in**, transcribed on the Mac | Droppy transcribes recordings on the Mac and copies the result; Crest transcribes meetings |
| Coding agents | Live Claude Code status in the ear, plus usage | Now common: Notchy, Crest and Droppy follow Claude Code, and Notchy and Crest approve its requests |
| Privacy | No account, no analytics. Local models and dictation keep everything on the Mac | Varies by app |
| Character | A mascot that watches the pointer and reacts | Not offered |

The honest picture: Notchy (free) and Crest and Droppy (paid) cover more ground in media, shelves and utilities, with lyrics, launchers and window tools that Xotch doesn't have. Xotch's bet is the assistant: an AI you can talk to, at the top of the screen, that does things in your day with your permission. The [website](https://pranava77.github.io/Xotch/#compare) compares eight apps feature by feature, with pros and cons for each, Xotch included; the research behind it, with sources, is in [COMPETITION.md](docs/COMPETITION.md).

## Proof

**Performance.** Measured with `top`, `sample` and `footprint` on an M5 Pro; method and history are in [PERFORMANCE.md](docs/PERFORMANCE.md).

| | Measured |
|---|---|
| Closed notch, three live activities taking turns | about 0.3% CPU |
| Memory, notch closed, fresh launch, two displays | 29 MB |
| Dictation: model load / 5 s of speech | 7 ms / about 30 ms |
| Dictation engine while idle | 0% CPU; it quits after two quiet minutes |
| The mascot's breathing and turns | No measurable CPU (Core Animation) |

**Privacy.** No account, no analytics, no telemetry. Xotch asks GitHub for new versions, which you can turn off. If you turn on the weather, the city you chose goes to Open-Meteo.
- Dictation and local models never leave the Mac.
- With a cloud AI, the only data sent is your messages, your chosen context, any screenshot you attach, and what the AI looks up to answer. Clipboard and notes are sent only after you click Allow.
- Files you send to your PC go straight to it over your own network, encrypted. So does what you type and click while you control it, and Xotch keeps none of that.
- API keys live in the Keychain.

**Quality.**
- A built-in self-test of more than fifty checks covers parsers, tool schemas, the speech engine's round trip, the mascot's motion and the audio analysis.
- A snapshot renderer draws every notch state to images, so changes are reviewed by eye.
- See [TESTING.md](docs/TESTING.md).

## Status and roadmap

**Now: public beta.** Feature-complete for daily use.
- Builds are not yet signed with a Developer ID, so testers approve Xotch once in System Settings.
- Xotch updates itself from GitHub releases. Until builds are signed, each new version asks for permissions again.

**Next.**
1. Developer ID signing and notarisation, so installs and updates are one click and permissions survive updates.
2. Approving Claude Code's requests from the notch, which Notchy and Crest already offer.
3. Talking to the AI by voice, joining dictation and the assistant.
4. Version 1.0.

## Get the beta

Xotch is a free public beta.

1. [Download Xotch.zip](https://github.com/Pranava77/Xotch/releases/latest/download/Xotch.zip), unzip it and drag **Xotch** to Applications.
2. Open it. Beta builds aren't notarised by Apple yet, so macOS says it "could not verify Xotch is free of malware". Press **Done**, not Move to Trash.
3. Open **System Settings › Privacy & Security**, scroll down to **Security**, and press **Open Anyway** next to "Xotch was blocked". Confirm with your password or Touch ID, then press **Open**. The button shows for about an hour after step 2.
4. Move the pointer to the notch. Xotch lives in the menu bar.

If **Open Anyway** doesn't appear, run this once in Terminal, then open Xotch as usual:

```bash
xattr -dr com.apple.quarantine /Applications/Xotch.app
```

It clears the "downloaded from the internet" mark on Xotch only. You don't need to turn Gatekeeper off for the whole Mac.

**Requirements.**
- macOS 14 Sonoma or later, on Apple silicon or Intel.
- Dictation needs Apple silicon and macOS 26; screen recording needs macOS 15.

Setup for the AI, dictation and Claude Code is in the [user guide](docs/GUIDE.md).

## For engineers

Start with **[ENGINEERING.md](docs/ENGINEERING.md)**: the principles, a system diagram, the concurrency rules, each subsystem, the performance budget, how to test and debug, and the decisions behind it all.

- **Native and small:** Swift 6, SwiftUI and AppKit, with no third-party Swift dependencies. One borderless panel per display, sized once, with clicks passing through outside the notch.
- **Modules:** each feature implements `NotchModule` (Home, AI, Dictation, Media, Calendar, Timers, Clipboard, Shelf, Capture, To-dos, Notes, Stats, Claude Code).
- **AI:** one streaming backend per provider (Ollama, OpenAI-compatible, Anthropic, Gemini) emitting text and tool calls. A tool loop with approval cards runs 20 notch tools.
- **Helpers in their own processes:**
  - `needle-helper` runs Whistle, because the engine can't unload its model;
  - a Perl-hosted bridge reads Now Playing, which macOS restricts to Apple-signed processes.
- **Debugging without a mouse:** `scripts/debug.sh` drives the running app (open, click, type, status, self-test, snapshots).

| Document | What's in it |
|---|---|
| [ENGINEERING.md](docs/ENGINEERING.md) | Architecture, rules, subsystems, budgets, testing, decisions |
| [GUIDE.md](docs/GUIDE.md) | Every feature, setup, shortcuts, permissions, questions |
| [DEVELOPMENT.md](docs/DEVELOPMENT.md) | Building, debug commands, architecture notes |
| [PERFORMANCE.md](docs/PERFORMANCE.md) | Budgets, measurements, what was fixed and how |
| [TESTING.md](docs/TESTING.md) | Manual checks and the permission audit |
| [COMPETITION.md](docs/COMPETITION.md) | The notch-app market, with sources |

<sub>Speech recognition by [Whistle](https://huggingface.co/Cactus-Compute/whistle) from Cactus Compute (Apache 2.0). Characters from [page-mascot](https://github.com/nilbuild/page-mascot) by Kamran Ahmed (MIT). Xotch is a working name.</sub>
