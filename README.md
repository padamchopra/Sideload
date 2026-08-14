# Sideload

A macOS menu bar app that builds and installs Android debug APKs onto an emulator or device. Add a git repo, then install from the main checkout or any local worktree — without changing that checkout.

Worktrees are discovered with `git worktree list`. They are not registered separately.

<p align="center">
  <img src="docs/screenshots/popover.png" width="280" alt="Sideload popover: emulator, project, and Install">
</p>

<p align="center">
  <img src="docs/screenshots/worktrees.png" width="340" alt="Search local worktrees and install from any of them">
</p>

## Install

```sh
make install
```

This builds a release binary and opens `/Applications/Sideload.app`.

Requires macOS 14+, a JDK (Android Studio’s JBR is detected automatically), and the Android SDK (`~/Library/Android/sdk` or `ANDROID_HOME`).

## Use

1. Add a repo (the folder with `.git`, or its `android/` directory).
2. Switch the main checkout’s branch if you want to install from that folder.
3. Or open **Worktrees**, search, and install from an existing local worktree.
4. If nothing is connected, Sideload starts the default AVD.

Merges to `main` publish a GitHub Release. Sideload checks that repo on launch and from **Check for updates**, then downloads and replaces `/Applications/Sideload.app`.

```sh
make test         # --self-test
make run          # debug build, then open
make screenshots  # refresh docs/screenshots
```
