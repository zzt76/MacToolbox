# MacToolbox

Small tools for the Mac, in one app. It runs in the background with a menu bar icon, so tools keep working after you close the window. Every tool starts switched off.

Needs macOS 14 or later on Apple silicon.

> [!NOTE]
> **A personal hobby project, made with [Claude](https://claude.ai) by Anthropic.** Most of the code was written by Claude (Claude Code), directed and tried out by me. It's shared as is, in case it's useful to someone else. I make no promises about it and take no responsibility for what it does to your Mac, your files or your data: use it at your own risk. Some tools rely on parts of macOS that Apple doesn't document (see [Things to know](#things-to-know)), so a macOS update may break them. Issues and suggestions are welcome, but I may not get to them.

## Tools

| Tool | What it does | Needs |
|---|---|---|
| Finder Menu | Adds your own actions to Finder's right-click menu: open in VS Code, Terminal and other apps, Cut and Move, Copy Path | |
| Mouse Scrolling | Reverses a mouse wheel's direction without changing the trackpad | Accessibility |
| Dock Previews | Shows an app's windows when you point at its Dock icon, in place of the Dock's name label. Windows with tabs get a row each, with a tile per tab. Click a window or a tab to bring it to the front | Accessibility, Screen Recording |
| Window Switcher | Switches the Windows way: Command-Tab steps through apps, each showing a picture of its front window, and Command-` through the current app's windows and tabs. Let go of Command to switch. Cards grow or shrink to fit how many windows are open, buttons on each card close, minimize, make full screen or quit, and the panel follows light or dark mode | Accessibility, Screen Recording |
| Auto Quit | Quits chosen apps, such as Preview or Acrobat, when you close their last window. Finder hides instead | Accessibility |
| Keep Awake | Stops the Mac sleeping for a set time | |

## Install

1. Download `MacToolbox-<version>.zip` from [Releases](../../releases) and open it.
2. Drag **MacToolbox** to your Applications folder.
3. Open it. The app isn't notarized by Apple, so macOS refuses the first time. Open **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. Or, in Terminal:

   ```
   xattr -dr com.apple.quarantine /Applications/MacToolbox.app
   ```

4. Turn on the tools you want. Each page says which permissions it needs.

Each update is a new download, and macOS asks for its permissions again: remove the old MacToolbox entries under Accessibility and Screen Recording in System Settings, then allow again. To check a download, compare `shasum -a 256 MacToolbox-<version>.zip` with the `.sha256` file next to it.

## Things to know

- **Window Switcher** turns off macOS's own Command-Tab and Command-` while it's on, and turns them back on when you switch it off or quit the app. If the app crashes, they come back the next time it opens, or when you log out.
- **Window Switcher** and **Dock Previews** need Screen Recording to picture windows, so macOS shows its screen recording indicator in the menu bar for a few seconds after they take pictures. Nothing is recorded or saved: the pictures stay in memory.
- **Finder Menu** sends clicks from Finder to the app as a link with a random code made on your Mac, so web pages can't use it. It never overwrites or deletes files.
- Settings are kept in `~/Library/Application Support/MacToolbox` and the app's preferences. Nothing is sent anywhere.

## Build it yourself

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```
brew install xcodegen
make install
```

This builds the app, quits the copy that's running, replaces the one in `/Applications` and opens it, printing the old and new versions. `make status` shows which copies exist and which one runs. `make test` runs the tests, and `make uninstall` removes the app.

Each build has a version like `0.1.0 (build 20261228.171230, da6e5cb)`: the date and time it was built, and the git commit. It's shown in the menu bar menu, in Settings and in About MacToolbox. Only one copy runs at a time: opening another hands over to the newest.

The first build makes `Config/Local.xcconfig`, which isn't committed. Without an Apple team in it, the app is signed for your Mac only, and macOS asks for permissions again after each build. To stop that, sign in to Xcode with your Apple ID and put your team ID in that file.

`make release` builds a zip for GitHub Releases into `build/release/`, with a checksum. It's signed ad hoc even if you set a team, so the download doesn't carry your Apple ID's name.

## Finder Menu

| Action | On files and folders | On empty space |
|---|---|---|
| Open in VS Code, Terminal and others you have installed | Yes | Yes |
| Cut | Yes | |
| Move, after a Cut | On one folder | Yes |
| Copy Path | Yes | Yes |

After a Cut, choose **Move**. Finder's own Paste would make a copy and leave the original where it was. Moving never overwrites: if the name is taken, the new item becomes `name 2`.

Apple's own menu items can't be removed or reordered. The menu doesn't appear in iCloud Drive, Dropbox, OneDrive or Google Drive folders. Finder's Undo doesn't undo a move made from this menu.

## How it's put together

- `App`: the app: main window, menu bar icon, settings.
- `FinderExtension`: the Finder extension. macOS runs it in a sandbox, so it only builds the menu and sends clicks to the app.
- `Packages/Toolbox`: the tools, one folder each, and what they share.

To add a tool, see `CLAUDE.md`.

## License

Copyright (C) 2026 The MacToolbox contributors.

This program is free software: you can redistribute it and/or modify it under the terms of the GNU Affero General Public License as published by the Free Software Foundation, version 3 of the License, or (at your option) any later version. It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See `LICENSE` for the full text.

In short: you may use, change and share it, but if you share a changed version, or offer it to others over a network, you must share its source code under the same license.
