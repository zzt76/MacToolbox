# MacToolbox

Small tools that make the Mac nicer to use, in one app. It lives in the menu bar, so the tools keep working after you close its window. Turn on the ones you like; everything starts switched off.

Works on macOS 14 or later, on Apple silicon.

## What it can do

**Window Switcher**: switch windows the Windows way. Command-Tab shows every app with a picture of its window, and Command-` shows the current app's windows and tabs. Let go of Command to switch. Each card has buttons to close, minimize, go full screen or quit, the cards resize to fit, and the panel follows light or dark mode.

**Dock Previews**: point at an app in the Dock to see its windows, and its tabs too. Click one to bring it forward.

**Finder Menu**: add your own items to Finder's right-click menu: open in VS Code, Terminal and other apps, Cut and Move, Copy Path.

**Mouse Scrolling**: reverse a mouse wheel's direction without changing the trackpad, with optional smooth scrolling.

**Auto Quit**: quit apps such as Preview when you close their last window.

**Keep Awake**: keep the Mac from sleeping for as long as you choose.

**Access Notice** (macOS 27.3 and later): hide the “Accessing keyboard and mouse” notice from the menu bar, for MacToolbox, the apps you choose, or all apps. Based on [Disbar](https://github.com/stuible/disbar).

## Install

1. Download `MacToolbox-<version>.dmg` from [Releases](../../releases), open it, and drag **MacToolbox** onto the Applications folder next to it.
2. Open MacToolbox from Applications. It isn't notarized by Apple, so the first time macOS asks: go to **System Settings › Privacy & Security** and click **Open Anyway**.
3. Turn on the tools you like. Each page says which permissions it needs.

After an update, macOS asks for permissions again: remove the old MacToolbox entries under Accessibility and Screen Recording, then allow the new one.

## Good to know

- While Window Switcher is on, it takes over Command-Tab and Command-`. Turn it off or quit the app and macOS's own switcher is back.
- Window pictures need the Screen Recording permission, so macOS shows its recording icon in the menu bar for a moment when a panel opens. Nothing is recorded or saved.
- Finder Menu never overwrites or deletes files: if a name is taken, the new item becomes `name 2`. It doesn't appear in iCloud Drive, Dropbox, OneDrive or Google Drive folders.

- Access Notice asks for access to two macOS settings files and changes only what hides the notice. It stays hidden while MacToolbox is closed, so turn the tool off before you delete the app.

## Build it yourself

You need Xcode and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```
brew install xcodegen
make install
```

This builds the app, replaces the copy in `/Applications` and opens it. `make test` runs the tests, `make status` shows which copies exist and which one runs, and `make uninstall` removes the app.

The first build makes `Config/Local.xcconfig`, which isn't committed. Put your Apple team ID there so macOS remembers permissions between builds. The code is in `App`, `FinderExtension` and `Packages/Toolbox`, one folder per tool; `CLAUDE.md` explains how to add one.

To release a new version, raise `MARKETING_VERSION` in `Config/Base.xcconfig`, commit and push, then run `make publish`. GitHub builds, tests and publishes it on the Releases page.

## Thanks

Access Notice is built on [Disbar](https://github.com/stuible/disbar) by Josh Stuible, who worked out how to hide the notice reliably. Disbar's code is used, with changes, under the MIT License: see [`App/ThirdPartyLicenses.txt`](App/ThirdPartyLicenses.txt). Disbar in turn credits u/JBMLHHT, @itspdfu, r/MacOSBeta, [NoLive](https://github.com/syscl/NoLive) and [Dimble](https://github.com/fif7y/dimble).

## License

Copyright (C) 2026 The MacToolbox contributors.

This program is free software: you can redistribute it and/or modify it under the terms of the GNU Affero General Public License as published by the Free Software Foundation, version 3 of the License, or (at your option) any later version. It is distributed in the hope that it will be useful, but WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See `LICENSE` for the full text.

In short: you may use, change and share it, but if you share a changed version, or offer it to others over a network, you must share its source code under the same license.
