# Shadow Note for iPad

A personal notes app for iPad and Apple Pencil, built with Apple's own tools (Swift, SwiftUI, PencilKit, PDFKit).

- Your notes are plain files on the iPad: **Files › On My iPad › Shadow Note**.
- A copy lives on **your own server** (the Shadow Note sync server on your PC). No account with any company.
- Same data format as the web version — see [`docs/FORMAT.md`](docs/FORMAT.md).
- The roadmap is in [`docs/PLAN.md`](docs/PLAN.md).

## Getting the app on the iPad
Every push builds the app on GitHub's Mac. Open **Actions → iPad build → the latest run → ShadowNote-ipa**
and download `ShadowNote.ipa`, then install it with AltStore or SideStore (free Apple ID).

## Building on a Mac
```
brew install xcodegen
xcodegen generate
open ShadowNote.xcodeproj
```
Tests for the core: `swift test --package-path Packages/ShadowCore`
