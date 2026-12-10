# Whiteboard for macOS

A native Mac app around the infinite whiteboard. Browser windows on the board are real WebKit views, so any site loads (GitHub, X, Google sign-ins, and so on), with working back/forward, a live address bar, cookies that persist, and downloads that go to ~/Downloads.

## Run it

1. Open `Whiteboard.xcodeproj` in Xcode 15 or later.
2. Choose the **Whiteboard** scheme and **My Mac**, then press ⌘R.

No Apple developer account is needed. The app is signed "to run locally". To keep a copy in Applications, use **Product → Archive → Distribute App → Copy App**, or drag `Whiteboard.app` out of the build folder (Product → Show Build Folder in Finder).

## Where your boards are saved

`~/Library/Application Support/Whiteboard/`

- `board.json` – every board, portal and element
- `assets/` – images, files and rendered document pages, one file each
- `board.backup.json` – the board as it was when the app last launched

## Updating the whiteboard itself

The whole board UI is `Whiteboard/whiteboard.html`. Replace that file with a newer version and rebuild. The same file still works on its own in a browser; when it runs inside this app it switches to native saving, native file dialogs and real browser windows.

## Notes

- Requires macOS 13 or later.
- Right-click the board → Inspect Element to open Web Inspector (macOS 13.3+).
- Browser windows sit above drawings on the board, like the browser version.
