# RightControls for macOS

Floats **Minimize (`—`), Maximize (`□`), and Close (`✕`)** buttons on the **top-right** of your active macOS window—and visually hides the native **left-side dots** with a color-matched cover.

Works on **Brave**, **Vivaldi**, Safari, Finder, VS Code, and other macOS apps (macOS 14+).

## Build & Run on Your Mac

Requires Xcode Command Line Tools (`xcode-select --install`).

```bash
chmod +x build-app.sh
./build-app.sh --install
```

That builds `RightControls.app`, installs it into `/Applications`, and launches it in your **top menu bar**.

## Permissions (One-Time Setup)

1. **Accessibility (Required):** On first launch, macOS prompts you—enable **RightControls** in *System Settings → Privacy & Security → Accessibility*.
2. **Screen Recording (Optional, for seamless left-dot hiding):** Click the **RightControls** menu bar icon → **Enable Auto Color Match (Screen Recording)…**, enable it, and relaunch RightControls. Without it, the cover uses standard Dark/Light titlebar gray.

## Menu Bar Options

- **Hide Left Dots** — toggle the left traffic-light cover on/off
- **Browsers Only** — restrict to Brave, Vivaldi, Chrome, Safari, etc.
- **Right Position** / **Dock Above Titlebar** — nudge the buttons if they overlap Brave/Vivaldi's top-right icons
- **Button Style** — Windows icons (`— □ ✕`) or colored dots
- **Maximize Button** — Windows-style Fill/Restore or macOS Fullscreen
