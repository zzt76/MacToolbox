# MacToolbox

A native macOS app holding many small tools, each with its own page. Mac only, Apple silicon, macOS 14 or later, Swift and SwiftUI.
It runs in the background with a menu bar icon, so tools keep working after the window closes.

**Current state:** seven tools (Finder Menu, Mouse Scrolling, Dock Previews, Window Switcher, Auto Quit, Keep Awake, Access Notice) build and pass their tests. Window Switcher and Access Notice haven't been tried by hand yet. `docs/PLAN.md` has the next steps. Update it when a step is done.

## Commands

| Command | What it does |
|---|---|
| `make test` | Runs the tests. Changes nothing on the Mac |
| `make build` | Makes the Xcode project and builds `build/DerivedData.noindex/Build/Products/Release/MacToolbox.app`, stamped with the date, time and git commit |
| `make install` | Builds, quits every running copy, replaces the one in `/Applications`, turns the Finder extension on, opens it, and prints the old and new versions |
| `make status` | Shows the installed and built versions, which copies are running, and which macOS knows about |
| `make uninstall` | Removes the app and its Finder extension. Settings are kept |
| `make project` | Makes `MacToolbox.xcodeproj` from `project.yml`, to work in Xcode |
| `make release` | Builds the download into `build/release/`: a disk image to drag the app from (`scripts/dmg.sh`; `Config/dmg/window-layout` is its Finder `.DS_Store`), signed ad hoc (no team ID inside), and its checksum. Only from committed code. A local one has this Mac's folder paths in its debug info, so share only GitHub's |
| `make publish` | Tags the version in `Config/Base.xcconfig` and pushes the tag. `.github/workflows/release.yml` then builds, tests and publishes it on GitHub, with notes from `.github/release-notes.md` (rewrite its "What's new" for each version). Publishes: ask first |

Run `make test` and `make build` before saying something works. `make install` doesn't restart Finder, but replaces the running app.

## Code

- `App`: the app shell. Launch, main window with the sidebar, menu bar icon, General settings. The app icon is `App/AppIcon.icon`: open it in Icon Composer (inside Xcode) to edit, or change its SVGs and `icon.json`.
- `FinderExtension`: the Finder extension. It only builds the menu and forwards clicks.
- `Packages/Toolbox`: a local Swift package.
  - `ToolKit`: the `Tool` protocol, saved settings (`ToolDefaults`), permissions, Accessibility helpers (`AX`), and shared views (`ToolPage`, `PermissionRow`, `Footnote`, `Warning`).
  - `FinderMenuCore`: what goes in the Finder menu, its settings file, and the link format. Compiled into the extension too, so Foundation only.
  - `Tools`: one folder per tool, plus `AllTools.swift`, which lists them.
  - `Tests/ToolsTests`: Swift Testing.
- `project.yml`, `Config/Base.xcconfig`: the Xcode project is made from these.

## Adding a tool

1. Make a folder in `Packages/Toolbox/Sources/Tools/` with a `@MainActor` class that conforms to `Tool`, or to `SwitchableTool` if it runs in the background and has an on/off switch.
2. Give it a new, stable `id`. Its saved settings use it as a prefix, so never change it.
3. Put its page in `makeView()`, using `ToolPage` so it looks like the others. Show a `PermissionRow` for each permission it needs. Give it a `color` for its icon, as System Settings does.
4. Put rules that need no UI in their own file, such as `XLogic.swift`, and test them in `Tests/ToolsTests`.
5. Add one line to `AllTools.swift`.

## Rules

- File actions never overwrite or delete the user's files. A clashing name becomes `name 2`.
- Keep logic out of views, in code that can be tested without UI. New logic gets a test.
- Tools start switched off. Nothing changes on the Mac until the user turns a tool on.
- Prefer Apple's frameworks. Ask before adding a dependency.
- Write UI text in plain, short English, and use standard Mac controls.
- Don't edit an `.xcodeproj` by hand. Change `project.yml`, then run `make project`.
- This will be a public repo. Never commit keys, Apple team IDs, personal paths or anything private. Team IDs go in `Config/Local.xcconfig`, which is ignored.
- Ask before pushing or publishing a release.

## Things that are easy to get wrong

- `xcode-select` still points at the Command Line Tools. The Makefile sets `DEVELOPER_DIR` to Xcode, so use `make` or set it yourself.
- Mark AppKit delegate classes `@MainActor` explicitly.
- AX observer callbacks run on the main run loop, so they call into `@MainActor` code with `MainActor.assumeIsolated`. The scroll event tap is the exception: it runs on its own thread so a busy main thread can't delay scrolling, and shares settings through a lock.
- Smooth scrolling swallows wheel events and posts its own pixel events at `.cgSessionEventTap`. They come back through its own tap, which lets them pass because they carry `TapWorker.marker` in `eventSourceUserData`. Don't post them at `.cgAnnotatedSessionEventTap`: macOS picks the target window before that point, so the events reach no app and nothing scrolls.
- macOS speeds up a mouse wheel as it spins faster, so its distances make the first clicks of a scroll feel slow. Smooth scrolling ignores that by default and moves a fixed distance per click.
- Dock Previews finds tabs through the Accessibility API: a short tab group near the top of the window whose radio buttons are the tabs. Don't require it to be wide: Chrome's tab strip is only as wide as its tabs. Apple's own tabs (Finder, Preview, Terminal) are each a separate window that the Accessibility API doesn't list, and they can be pictured even while hidden. `TabLogic.groups` matches them to tabs by title, or in window-number order. Browsers draw only the front tab. Acrobat shows nothing inside its windows to the Accessibility API, so its tabs can't be read. The search has a budget and skips web areas, because a browser window holds thousands of elements.
- `CGWindowListCopyWindowInfo` with `.optionAll` is not front to back: after switching windows it can still list the old front window first, and hidden tab windows ahead of the one in front. Use `WindowFinder.windowList()`, which puts the on-screen windows first in `.optionOnScreenOnly`'s order. The switcher takes the first window as the one you're in.
- To see how apps describe their windows and tabs, quit MacToolbox and run `open -n -a MacToolbox --args --dump-windows <file> <bundle id>...` (`WindowDump.swift`). It has to be launched with `open`, so it runs with the app's own permissions. `--tab-test <file> <bundle id>...` presses the next tab as the switcher does and reads back which one the app says is in front, and `--focus-test <file> <bundle id>` brings the app's second window forward and reads the window order. Both change what's on screen for a second. It exits when done; wait for it to exit before reopening the app, or `open` only brings the report instance forward and the tools never start.
- Event taps and AX observers need the Accessibility permission, and window pictures need Screen Recording. Tools listen for `Permissions.changed` and start when it's granted.
- Without a team in `Config/Local.xcconfig`, builds are signed ad hoc and macOS forgets permissions after each build. Remove the old entry in System Settings and allow again.
- After changing signing settings, run `make clean` first. Otherwise Xcode keeps the old signature on the cached extension and the build fails with "Embedded binary is not signed with the same certificate".
- The extension must stay sandboxed or macOS won't load it. It has read-only access to files, so anything that changes files belongs in the app.
- Everything in the Finder menu is packed up and sent to Finder each time it opens. Give items small images from `MenuIcon`, never `NSWorkspace`'s icon itself: that holds every size up to 1024 pixels and takes about 50 ms to pack.
- Finder returns a copy of the clicked menu item. Rely only on its `tag`, not `representedObject`.
- The extension sends work to the app as a `mactoolbox://` link. Any web page can open such a link, so keep the token check in `Request`. The app makes a random token per Mac at launch, in `~/Library/Application Support/MacToolbox/link-token`, and the extension reads it there. Don't build a token into the app: a downloaded copy would give it to everyone.
- `NSHomeDirectory()` in the extension is its sandbox container. Use `MenuSettings.fileURL` for the real location.
- Finder doesn't show the menu in iCloud Drive, Dropbox, OneDrive or Google Drive folders. That isn't a bug here.
- Keep only one copy of the app known to macOS, or two Finder extensions load and links can open the wrong copy. `make build` makes macOS forget the built copy, `make install` forgets every copy but `/Applications`, and the `.noindex` folder keeps Spotlight from finding the built one. `scripts/mtb.sh` does the install, uninstall and status work.
- Finder can load the extension twice, and then every item in its menu shows twice. This happens when the extension is on while both `lsregister -f` and `pluginkit -a` register it, so `make install` switches it off first. To check, `pgrep -fl FinderExtension.appex`: two started in the same second mean it happened.
- Only one copy may run, or every tool works twice (two scroll reversers cancel out). At launch, `SingleCopy` hands over to a running copy that's as new or newer, passing on a Finder link if there is one, or asks older ones to quit. A copy whose app was replaced on disk after it started counts as older.
- Never quit with `NSApp.terminate` from inside a main-queue block (a `Task`, `DispatchQueue.main.async` or a dispatch source) without going through `RunLoop.main.perform`. `applicationShouldTerminate` may wait, and a reply sent through the main queue can't arrive while a main-queue block is running: the app hangs half quit, and if it's in front, the menu bar stops responding.
- Accessibility requests to other apps run on the main thread. `AX.limitWaiting` caps each at 1 second, so a busy app can't freeze MacToolbox for long. Keep searches through other apps' windows on a time budget too.
- Window Switcher turns off macOS's own Command-Tab and Command-` (symbolic hot keys 1, 2 and 27, through `CGSSetSymbolicHotKeyEnabled`), because while they're on, no event tap sees those keys. The switch lasts until it's turned back on or you log out, so the tool turns them back on when it stops, when the app quits, while a password field hides keys (secure input), and at the next launch after a crash (`NativeShortcuts.restoreIfLeftOff`). Its key tap runs on its own thread, like the scroll tap, and the key rules are in `SwitcherKeys` so they can be tested.
- Dock Previews and Window Switcher share the panel window (`PreviewPanel`), `panelBackground()` and `WindowPictures`, which keeps recent pictures so a panel opens with them and swaps in new ones. Dock Previews lays out tiles with `PreviewLayout`; the switcher uses cards sized to each window's shape, in balanced rows (`CardLayout`).
- The tab search runs off the main thread, so anything waiting for it must check it's still wanted when it returns: Dock Previews counts hovers (`request`) and the switcher counts openings (`opening`). A late result must never hide or replace a newer panel.
- The switcher never waits before switching: the window list comes first and takes milliseconds, so a quick press switches at once. Pictures and Command-`'s tabs fill in later. The one exception: a quick Command-` that would land on the window already in front (one window with tabs, found later) waits up to `SwitcherLogic.commitTabWait` for the tabs, then goes to the next tab (`selectionWithTabs`). Both panels take pictures only while they're shown, never in the background or on a quick press, because every picture turns on macOS's screen recording indicator for several seconds. They open with the last pictures (`WindowPictures`) and swap in new ones. It opens on the screen with the front app's front window (else the pointer's), chosen once per opening. Auto size picks the biggest cards that fit, so more windows add rows (`SwitcherLogic.autoLayout`).
- Window pictures come from the window server through `PrivateCapture` (`CGSHWCaptureWindowList`, not in public headers, as other switchers use): about 9 ms a window. If it's missing or returns nothing, `WindowFinder.thumbnails` falls back to ScreenCaptureKit. Both need Screen Recording, and on macOS 27 both turn on the screen recording indicator: the private call goes through `replayd` too. To see it, run `/usr/bin/log show --last 5m --predicate 'process == "ControlCenter" AND category == "sensor-indicators"'`. `--capture-test <file>` (quit MacToolbox, then `open -n -a MacToolbox --args --capture-test <file>`) times the private capture.
- On macOS 26 and later the panels use Liquid Glass over a frosted layer. Glass alone barely blurs what's behind it, and the Dock's name label, which Dock Previews covers, showed through. Check with `#available`, since the app still runs on macOS 14.
- Access Notice hides macOS 27.3's "Accessing keyboard and mouse" Live Activity and the icon that replaces it. `AccessIndicator/Disbar` holds code ported from Disbar 1.7.3 (MIT): keep the header on each file and `App/ThirdPartyLicenses.txt`, which the About window shows. Its timings and retries come from how MenuBarAgent behaves, so don't simplify them without testing on a real menu bar. The tool isn't listed on older macOS.
- Access Notice changes settings outside the app, saves the originals first (`access-indicator.original…`), and puts them back when switched off or by `make uninstall` (`--put-back-notice`). Quitting leaves the notice hidden. While it's on, it runs `/usr/bin/log stream` to see a new icon in time.
- `AXUIElementSetMessagingTimeout` on the system-wide element applies to the whole app. Only `AX.limitWaiting` may call it: Disbar's 0.2 s there would break the other tools.
- In Swift Testing, `#expect` can't wrap a mutating call or a nested `#require`. Store the value first.

To see whether the extension is loaded: `pluginkit -m -i io.github.zzt76.MacToolbox.FinderMenu` (`+` means on).
