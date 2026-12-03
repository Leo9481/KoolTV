# Change Log — Reliability, Playback & Performance Fixes

**Base revision:** `784d436` (`main`)  
**Branch:** `fix/reliability-and-performance`

This file documents every individual change made so any item (or the entire branch) can be easily reviewed or reverted.

- **Revert everything at once:** `git revert <commit-sha>` (or close the PR without merging).
- **Revert a single file:** `git checkout 784d436 -- <path/to/file>`

---

## 1. `Sources/Library.swift`

1. **`Library.backup` — Safe dictionary construction**
   - **Before:** `Dictionary(uniqueKeysWithValues: channels.map { ($0.id, $0) })`
   - **After:** `Dictionary(channels.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })`
   - **Why:** Prevents a fatal crash if a provider ever supplies duplicate channel IDs.

2. **`Library.apply(_:from:)` — Deduplicate incoming catalogue**
   - **Before:** Appended `catalogue` directly without deduplicating by `id`.
   - **After:** Deduplicates `catalogue` preserving first occurrence before checking empty and replacing non-manual channels.
   - **Why:** Prevents duplicate IDs from failing subsequent `Library.validate()` checks.

3. **`Library.validate()` — Extracted in-memory validation**
   - **Before:** Invariant checks lived inline inside `Library.read(_:)`, forcing `LibraryDisk.write` to re-decode JSON (`_ = try Library.read(bytes)`) on every save.
   - **After:** Extracted `Library.validate()` and called it from both `Library.read(_:)` and `LibraryDisk.write(_:trustedCurrent:)`.
   - **Why:** Eliminates a full 10,000+ channel JSON decode on every favourite star/reorder while keeping the exact same validation guarantees.

4. **`LibraryDisk.preserveCorrupted()` & `LibraryDisk.corrupted`**
   - **Before:** No helper existed to preserve unreadable local files before resetting.
   - **After:** Added `corrupted` URL (`library.json.corrupted`) and `preserveCorrupted()`, which atomically copies any existing `file` / `previous` files to `.corrupted` backups.
   - **Why:** Supports the confirmed **Start fresh** recovery action without destroying the damaged file.

5. **`LibraryDisk.write(_:trustedCurrent:)` — Skip redundant previous-file decode when trusted**
   - **Before:** Always read `file`, decoded the entire JSON via `Library.read(current)`, and wrote `previous`.
   - **After:** Added `trustedCurrent: Bool = false` (defaulting to `false` so standalone callers and existing tests behave identically). When `Store` knows `file` is already valid, it rotates `file` to `previous` without re-decoding 10,000+ channels on the main thread.
   - **Why:** Eliminates the second full JSON decode on every favourite toggle/reorder while preserving atomic `.previous` rotation and exact error reporting.

---

## 2. `Sources/Store.swift`

1. **Cached derived indexes (`channelsByID`, `favoriteSet`, `countries`, `categories`)**
   - **Before:** `Home.body` rebuilt channel dictionaries, favourite sets, and sorted country/category arrays on every SwiftUI render / D-pad focus change.
   - **After:** Added `rebuildIndexes()` on `Store`, called in `init`, `save`, and `reset`.
   - **Why:** Avoids O(N log N) work across 10,000+ channels on every focus move.

2. **`Store.init` — Atomic in-memory assignment on recovery**
   - **Before:** Assigned `library = try Library.read(...)` before `if file != disk.file { try disk.write(library) }`, leaving `library` mutated if the write threw.
   - **After:** Decodes into a local `loaded` constant and assigns `library = loaded` only after any migration/recovery write succeeds. Also tracks `currentFileTrusted`.
   - **Why:** Prevents inconsistent in-memory state if writing back a recovered file fails.

3. **`Store.loadDefaultIfNeeded()` — Respect `save(next)` result**
   - **Before:** Ignored the `Bool` return value of `save(next)` and unconditionally cleared `catalogueStatus = nil`.
   - **After:** Checks `if !save(next)` and surfaces `error ?? "Could not save Kool.to channels."` in `catalogueStatus`.
   - **Why:** Prevents silently swallowing a storage error during first-launch catalogue load.

4. **`Store.reset()` & `Store.needsRecovery` — "Start fresh" recovery**
   - **Before:** If all local copies were unreadable and the user had no external backup URL, `readable` stayed `false` permanently and all saves were blocked.
   - **After:** Added `needsRecovery` (`!readable`) and `reset()`, which preserves damaged files via `disk.preserveCorrupted()`, writes a fresh `Library()`, and restores `readable = true`.
   - **Why:** Gives users without an external backup a safe, confirmed way to recover.

---

## 3. `Sources/Provider.swift`

1. **`Transport.request(_:upload:)` — Streaming 8 MB download cap**
   - **Before:** Used `session.data(for:)` and checked `data.count <= 8_000_000` only *after* downloading the full response into memory.
   - **After:** Uses `session.bytes(for:)`, rejects `http.expectedContentLength > Int64(maxBytes)` up front, and aborts immediately if streamed bytes reach `maxBytes` (`8_000_000`).
   - **Why:** Prevents OOM if a catalogue or backup URL accidentally points to a large file or live stream.

2. **`JSONProvider.playback(for:)` & `KoolLive.isResolver(_:)` — Case-insensitive scheme/host validation**
   - **Before:** Checked `url.scheme == "http"` / `url.host != nil` / `url.host == "kool.to"` case-sensitively without rejecting empty hosts.
   - **After:** Uses `.lowercased()` comparisons and `!(url.host ?? "").isEmpty`, matching `https(_:)` in `Library.swift`.

3. **`KoolLive.load(fetch:)` — Skip malformed entries & bound pagination**
   - **Before:** Made `Page.Item` fields non-optional and threw `LibraryError.invalid` on any single malformed channel, aborting the entire catalogue; had no maximum page count.
   - **After:** Made `Page.Item` fields optional, trims channel names, skips invalid individual entries (`continue`), and caps pagination at `KoolLive.maxPages = 500`.
   - **Why:** Prevents a single unexpected upstream entry from emptying the entire catalogue on a fresh install, and bounds runaway pagination.

---

## 4. `Sources/PlayerScreen.swift`

1. **Stop and unmount `VideoPlayer` on failure**
   - **Before:** Rendered `VideoPlayer(player: player)` behind the `failure` overlay in a `ZStack` without calling `stop()`.
   - **After:** Conditionally renders either the `failure` overlay or `VideoPlayer` + `ProgressView`, and calls `fail(_:)` (which invokes `stop()`) on any playback failure.
   - **Why:** Prevents `AVPlayerViewController` from capturing tvOS remote focus away from **Retry** and **Back to channels** when a stream fails mid-playback.

2. **`AVAudioSession` setup & diagnostic error details**
   - **Before:** Did not configure `AVAudioSession`; ignored `active.status == .failed`; showed only `"Unable to play <name>."` with no error detail.
   - **After:** Sets `AVAudioSession` category `.playback` (mode `.moviePlayback`), observes `active.publisher(for: \.status)`, and displays `failureDetail` (localized error description) on the error overlay.
   - **Why:** Improves audio routing reliability on Apple TV and makes stream/network failures diagnosable.

---

## 5. `Sources/KoolTV.swift`

1. **`Home` — Use cached `Store` indexes, persist country filter, hide empty filters, clear stale filters, align icons**
   - **Before:** Rebuilt `Dictionary`, `Set`, and sorted filter arrays in `Home.body`; stored `country` in ephemeral `@State`; showed an empty **Category** menu; kept stale `country`/`category` selections after catalogue changes; omitted `.frame(width: 76, height: 48)` on the fallback SF Symbol icon.
   - **After:** Reads `store.channelsByID`, `store.favoriteSet`, `store.countries`, and `store.categories`; persists `country` across app restarts via `@AppStorage("selectedCountry")` (falling back to unfiltered if the current catalogue has no countries); hides empty filter menus; resets stale `country`/`category` via `.onChange`; gives the fallback icon the same `76×48` frame.

2. **`Editor` — Trim channel name and surface save errors**
   - **Before:** Trimmed `name` only in `.disabled(...)` (saving untrimmed text) and had no error display inside the `.fullScreenCover` when `store.add` failed.
   - **After:** Saves `trimmedName` and displays `store.error` in red inside `Editor`.

---

## 6. `Sources/SettingsScreen.swift`

1. **Trim whitespace on `source` and `address` URLs**
   - **Before:** Passed raw `source` and `address` strings to `URL(string:)`, causing trailing spaces from Apple TV Remote keyboard/dictation to silently disable buttons.
   - **After:** Added `sourceURL` and `backupURL` computed properties that trim whitespace and newlines before validating `https(...)`.

2. **Confirmed "Start fresh…" recovery action**
   - **Before:** No UI option to reset an unreadable local library without an external backup.
   - **After:** When `store.needsRecovery` is `true`, displays a **Start fresh…** destructive button with a `.confirmationDialog` that calls `store.reset()`.

---

## 7. `Tests/CoreTests.swift`

1. Added `testKoolLiveSkipsMalformedItems()` verifying that malformed items are skipped while valid items are trimmed and loaded.
2. Added `testStoreStartFreshPreservesCorruptedFile()` verifying `needsRecovery`, `store.reset()`, preservation of `library.json.corrupted`, subsequent saves, and cached `countries`/`categories` indexes.

---

## 8. UI Overhaul, Poster Grid & Live Preview (`feat/ui-overhaul-and-preview`)

1. **`Sources/Theme.swift` (new)**
   - Deep obsidian dark cinema palette (`Theme.background`, `Theme.surface`, `Theme.surfaceElevated`, `Theme.accent`, `Theme.gold`), deterministic per-channel broadcast accent colors (`Theme.accentColor(for:)`), and 2-character monograms (`Theme.monogram(for:)`).
   - Custom tvOS focusable `ButtonStyle`s: `PosterCardButtonStyle`, `SidebarButtonStyle`, and `ActionPillButtonStyle` with spring focus elevation, luminous focus borders, and ambient shadows.

2. **`Sources/PreviewPlayer.swift` (new)**
   - Non-focusable `AVPlayerLayer` wrapper (`PreviewVideoLayer`) so live preview never captures tvOS D-pad focus.
   - `PreviewController` with a 3-second debounce timer: staying focused on a channel for 3 seconds resolves and plays its stream in the top-right 16:9 mini-player, and immediately stops when focus moves away or any modal/player opens.
   - `HeroPreviewBar` displaying the focused channel's monogram badge, title, country/category pills, live status, and 16:9 mini-player preview.

3. **`Sources/KoolTV.swift`**
   - Replaced the vertical list of default grey tvOS pills with a 4-column `LazyVGrid` of dark broadcast poster cards (`ChannelPosterButton`) featuring centered channel titles, subtle monogram watermarks, country/LIVE pills, and gold favourite stars.
   - Redesigned the left navigation sidebar (`300pt`) with live wordmark, favourite/all counts, and remote-control hints.
   - On **All channels** (non-manual channels), holding Select now directly adds or removes a channel from Favourites with a floating toast confirmation instead of opening a 1-option menu. **Favourites** (reorder/remove) and manual channels (edit/delete) retain their multi-option context menu.
   - Gave `Editor` an opaque dark cinema backdrop (`Theme.background`) and elevated card container so it no longer bleeds transparently over the channel list.

4. **`Sources/SettingsScreen.swift` & `Sources/PlayerScreen.swift`**
   - Added opaque dark cinema backdrops (`Theme.background` / `Color.black`) and grouped card sections so Settings and Player error screens are crisp and fully legible.

5. **`Package.swift` & `UITests/RemoteTests.swift`**
   - Excluded tvOS-only `Theme.swift` and `PreviewPlayer.swift` from the macOS SwiftPM `KoolTVCore` target.
   - Updated `RemoteTests.testRemoteChannelRoundTrip` to press `.right` between the first two poster cards in the 4-column grid.

### Follow-up Polish (`feat/ui-overhaul-and-preview`)
- **Sidebar typography & width (`Sources/KoolTV.swift`, `Sources/Theme.swift`):** Widened sidebar to `350pt`, tightened inner button padding, and switched sidebar labels to explicit `24pt` single-line typography (`lineLimit(1)`, `minimumScaleFactor(0.8)`) with monospaced count badges so **Favourites**, **All channels**, **Add channel**, and **Settings** never wrap awkwardly on 1080p/4K tvOS displays.
- **Quick "Sky" search button (`Sources/KoolTV.swift`):** Added a toggleable **Sky** pill button right next to the Country filter that sets `query = "sky"` (or clears `query = ""` when pressed again).
- **Favourites persistence across cache purges & updates (`Sources/Store.swift`, `Sources/KoolTV.swift`, `Tests/CoreTests.swift`):** Mirrored the compact `Backup` JSON to `UserDefaults.standard` (`"KoolTV.favouritesBackup"`) on save and auto-restored it on launch if `Library/Caches/KoolTV/library.json` was purged by tvOS. Added `testFavouritesSurviveCachePurgeViaUserDefaults`.
- **tvOS Layered App Icon & Top Shelf (`Assets.xcassets`, `project.yml`):** Added a layered `App Icon & Top Shelf Image.brandassets` catalog featuring a poster-card-style dark crimson/sapphire gradient Back layer and a transparent Front layer with a minimal TV + satellite dish in the center for native Apple TV 3D parallax.
- **Split CI build & test jobs (`.github/workflows/build.yml`):** Moved `swift test` into its own parallel `unit-tests` job so the `build` job produces and uploads `KoolTV-unsigned` IPA faster without waiting on tests.
- **Fullscreen TV channel surfing (`Sources/PlayerScreen.swift`, `Sources/KoolTV.swift`):** Wrapped `AVPlayerViewController` in a dedicated `ChannelSurfingPlayerViewController` (active only in fullscreen playback). By default (**Channel Surf Mode**), D-pad Up/Down (and Siri Remote Up/Down swipes) zap to the previous/next channel in the current filtered list (Favourites only, or All channels matching the active Country/Category/Search filters), D-pad Left/Right are ignored, Select flashes the auto-hiding Channel OSD banner, and Menu exits back to the last zapped channel. Long-pressing Play/Pause toggles between **Channel Surf Mode** and standard **Player Controls Mode**.
- **Long-press Select favourite fix (`Sources/KoolTV.swift`):** Replaced the fragile timestamp check with per-card `suppressNextSelect` state so releasing Select after a long press to add/remove a favourite never accidentally opens the stream.
