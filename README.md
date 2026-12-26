# Karb

English · [Polski](README.pl.md)

A free, open source control center for the MacBook notch. *Karb* is Polish for "notch".
No account, no trial, no tracking. macOS 14 or later; Macs without a notch get a virtual one.

**[Download Karb.dmg](https://github.com/MARFIK1/Karb/releases/latest/download/Karb.dmg)** · [What is new](https://github.com/MARFIK1/Karb/releases)

![Dashboard](docs/dashboard.png)

## Install

1. Open `Karb.dmg` and drag Karb to Applications.
2. Open Karb. macOS blocks it the first time, because the app is not notarized by Apple.
3. Go to System Settings → Privacy & Security, scroll down and click **Open Anyway**.

**[See every step with pictures](docs/install.md)**

Move the pointer over the notch to open it. Right-click it for Settings and to quit, or use Karb's icon in the menu bar: a small rectangle with a thicker bar at the top.

**New versions** come with one click: Settings → General → **Check now**, then **Update**. Karb downloads the new version, restarts and
keeps your settings. Version 0.4 and older cannot do this yet, so [install the newest one by hand](docs/install.md#later-getting-a-newer-version) once more.

## Build from source

You need only the Xcode Command Line Tools (`xcode-select --install`).

```bash
scripts/build.sh
open build/Karb.app
```

To keep it, copy `build/Karb.app` to Applications. `scripts/package.sh` makes `build/Karb.dmg` for Apple Silicon and Intel.

## Make it yours

![Customizing the open notch](docs/customize.png)

- **First start:** choose English or Polish, then pick a set (Music, Work and study or Minimal) and Karb shows only its modules. The rest wait under "…" in the
  open notch. Then pick up to eight apps; the ones you use most are already chosen. Settings → General → Starter sets opens this choice again.
- **Island:** Settings → Closed island. Pick a ready-made layout, or drag the cover, title, buttons, progress, clock, date, battery, weather, CPU or next event
  to the left, to the right or under the camera. There is one layout for music and one for the rest of the time.
- **Open notch:** click the sliders icon. Drag widgets and module icons into a new order, change, add or remove them.

<img src="docs/island.png" width="480" alt="Island editor">

- **Only music:** Karb shows Spotify, Apple Music and YouTube Music, and nothing else that plays. YouTube Music is off until
  you turn it on in Settings → Music, because macOS asks for permission. It works in Safari, Chrome, Brave, Edge and
  other browsers based on Chromium, not in Firefox.

The island also says by itself what is going on:

<img src="docs/live.png" width="780" alt="Four notices on the island: a file is downloading, the time is up, the battery is charging, and a video call begins soon">

- **Downloads:** while a browser downloads a file, a ring on the island closes, and a check mark says that it is there. The open notch then
  has **Open** and **Show in Finder**, and **Cancel** while it lasts. Tried with Brave. Turn it off in Settings → Closed island.
- **Timer:** click **Timer** on the dashboard and choose how long. The island counts down, and when the time is up a bell rings for half a minute at most,
  or until you move the pointer to the island. With **Then sleep** the Mac goes to sleep instead, which is handy for music in the evening.
- **Battery:** plug in the charger and the island says when the Mac will be full. It warns at 20% and 10%, and then a small red sign stays until the charger is back.
  Headphones show how much they have left when they connect, if they tell your Mac. Settings → Closed island turns each of these off.
- **Video calls:** two minutes before a call from your calendar the island shows its name and a **Join** button, which stays until five minutes after the start.
  It finds links to Zoom, Google Meet, Microsoft Teams, Webex, Whereby and FaceTime. Karb sees what the Calendar app on your Mac shows and needs access to it.
- **Out of the way:** ⌃⌥H hides the island and brings it back. It also hides by itself while a video plays full screen, and shrinks into the menu bar while a window, such as a browser with its tabs, is under it.
- **Slipped off:** when the pointer leaves the open notch by accident, come back within half a minute and everything is as you left it. Text you typed waits for 10 minutes.
- **Language:** Karb starts in the language of your Mac, English or Polish. Settings → General → Language changes it at once, and only in Karb.
- **Text size:** Settings → Appearance makes everything on the island larger, with lighter greys.
- **Keyboard:** set a shortcut for opening the notch in Settings → Keyboard shortcuts. In the open notch, arrows move an outline, Return runs what it is on and Esc closes.
- **Less motion:** with Reduce motion on in System Settings → Accessibility → Motion, the notch fades in and out instead of growing.
- **Undo:** the last 20 changes to the layout can be taken back, in the open notch or with ⌘Z in Settings.
- **Colors:** Settings → Appearance has ready-made colors and a frame around the notch: none, the same color, one that follows the
  cover of the song, or your own.
- **Profiles, shortcuts, drop actions** and more are in Settings. Each section has a button that restores its defaults, and that can be undone too.

## What it does

| Area | Features |
| --- | --- |
| Dashboard | One to five widgets per profile, profiles that switch by time of day, the apps from your Dock that you use most (or your own choice), quick actions you choose (headphones, AirDrop, screenshot, Downloads, dark mode, stay awake, mute, timer, Bluetooth), Shortcuts, mirror |
| Media | Spotify, Apple Music and YouTube Music: title, seeking, transport, covers, synced lyrics from LRCLIB; a music card on the lock screen, with the words of the song when turned on |
| Planning | Calendar with search, a Join button before video calls, tasks with trash and Reminders sync, notes, Pomodoro, day timeline |
| Wellbeing | Screen time by app and category, breaks, water, breathing, stretching, 20-20-20 eye breaks |
| Translation | With Apple, Ollama or OpenAI |
| Programming tools (off at first) | Claude Code sessions with allow and deny buttons, GitHub and GitLab reviews |
| Files | Downloads on the island, shelf, and drop actions: AirDrop, zip, unzip, convert, copy, move, iCloud Drive, open, trash |
| Windows | Drag a window to the top and drop it on one of 15 layouts |
| System | CPU, memory, storage, network, battery, Bluetooth devices with their battery levels, volume and brightness notices |

Every module can be hidden or dragged to another place, and most open in their own window. English and Polish.

## Not there yet

- Other music services
- Cursor sessions
- Bitbucket and Jira
- Replying to notifications
- Switching profiles with macOS Focus
- More languages

## Permissions and privacy

Everything is optional and asked for only when you turn a feature on.

| Permission | Used for |
| --- | --- |
| Accessibility | Window snap, notifications |
| Automation | Spotify, Apple Music, YouTube Music tabs in your browser, dark mode toggle |
| Calendar, Reminders | Events, task sync |
| Bluetooth | Connect and disconnect your devices, battery levels |
| Camera, Location | Mirror, local weather |

Data lives in `~/Library/Application Support/Karb`; tokens live in the Keychain. To choose the first apps for the dashboard, Karb looks at your Dock and
on how many days macOS says you used them; this stays on your Mac. Browsers tell macOS how far a download is,
and Karb gets it from there. It does not look into the Downloads folder and keeps no list. Karb contacts the network only for
the weather (Open-Meteo), lyrics when turned on (LRCLIB gets the title, artist, album and length of the song), covers (Spotify gets the track id, Apple the title and artist, each only for its own player), YouTube Music when turned on (YouTube gets the id of the song, for its title and cover), code reviews,
the translation server you choose, and GitHub when you click **Check now**, or once a day when **Tell me about new versions** is on (off by default). Karb only asks what the newest version is, and
downloads it only after you click **Update**.

Claude Code and code reviews appear after you turn on **Programming tools** in Settings → General.
Answering Claude Code from the notch is off until you turn it on in Settings → Tools → Claude Code. That adds a `PermissionRequest`
hook to `~/.claude/settings.json` (a copy is kept as `settings.json.karb-backup`). The hook talks to Karb over a socket only
your user can open, and prints a decision only after a click; otherwise Claude Code asks as usual. When you answer in Claude
Code instead, Karb sees that in the session's transcript and takes the question down.

Karb is signed with a key of its own and not with one from Apple. That is why macOS blocks the first start, and also why your permissions
stay after an update: Karb installs only a version signed with the same key. Builds you make yourself are signed ad hoc, so macOS may forget the Accessibility
permission after each of them. If window layouts stop working, click **Repair** in Settings → Files and windows. `scripts/signing-key.sh` makes a key for
your own builds, and `SIGN_ID` signs them with a certificate you already have.

## Development

```bash
DEBUG=1 scripts/build.sh      # fast incremental build
scripts/test.sh               # tests, with a temporary data folder
scripts/check-strings.sh      # finds texts without a translation
build/Karb.app/Contents/MacOS/Karb --snapshot shots   # renders every screen with sample data
```

`Core` holds settings and shared UI, `Notch` the window and its states, `Services` data sources, `Modules` the views.
To add a module: a case in `ModuleID`, a view, and a line in `ModuleView`.
To add something to the island: a case in `IslandItem` with a name, icon and width, and its view in `IslandItemView`.
See [CONTRIBUTING.md](CONTRIBUTING.md).

Hold something colorful at the camera for a second and the notch takes its color. Karb reads the True Tone light sensor for
this, not the camera, and stores nothing. In a dark room choose "Scan a color" from the notch's right-click menu: the screen
then lights the object for a few seconds. In Settings you can also let the screen light things up by itself. This is one of the frames
in Settings → Appearance and is off until you choose it.

These private parts of macOS are used: SkyLight to show the music card above the lock screen and to notice full-screen apps, IOKit's HID events for the
light sensor, DisplayServices for brightness, and MediaRemote for what is playing,
read through the built-in `osascript` because macOS 15.4 and later do not answer ordinary apps. A macOS update may break any of these.

## License

MIT
