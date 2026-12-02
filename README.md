# KoolTV

KoolTV is a native Live TV player for Apple TV running tvOS 17 or later. It opens in Favourites. The first launch loads Kool.to Live TV. Open All channels to browse or search, then hold Select to add a favourite. No account or iCloud entitlement is required.

## Provider setup

KoolTV follows the Kool.to Live TV add-on’s paginated catalogue and resolves a selected channel when playback starts. Settings → Load Kool.to Live TV refreshes the lineup or returns to it after using a custom feed. Existing custom catalogues remain selected. Catalogue and resolver traffic use HTTPS. The add-on can return HTTP HLS streams, so the app enables the AVFoundation media transport exception. Channel availability depends on the upstream station and network. [Live add-on manifest](https://kool.to/live/mhub-addon.json)

In **Settings → Authorized Live TV provider**, enter the HTTPS address of a JSON file in this format, then choose **Load or refresh channels**. The example uses reserved, non-playable addresses.

~~~json
{
  "version": 1,
  "provider": "community-tv",
  "channels": [
    {
      "id": "news-it",
      "name": "Local News",
      "country": "Italy",
      "category": "News",
      "logo": "https://example.invalid/news.png",
      "resolver": "https://example.invalid/resolve/news-it"
    }
  ]
}
~~~

Supply exactly one of **stream** (a durable, authorized HTTPS stream) or **resolver** (an HTTPS GET returning JSON such as {"url":"https://example.invalid/live.m3u8"} at play time). Names and IDs are required. Country, category and logo are optional. Use logo artwork you have permission to display. Provider and channel IDs are public identifiers up to 120 ASCII letters, digits, hyphens, underscores or periods. The provider namespaces "manual" and "kool-live" are reserved. Keep IDs stable across renames and stream changes. Configure only Live TV feeds.

A successful refresh switches the active catalogue. Missing favourites retain their names and order and reconnect when the same provider and channel IDs return. Empty, malformed and failed refreshes keep the last saved catalogue. Refresh from Settings after a provider updates a static URL. Retry in the player resolves a resolver-backed channel again. Playback uses AVPlayer and its native media controls. Provider-specific login, DRM and custom request headers require a separate supported integration.

## Using the remote

Use the sidebar for Favourites, All channels, Add channel and Settings. In All channels, search by name or filter by country and category. Select a row to play. Hold Select to favourite, reorder or manage a channel. Manual channels also support editing and deletion. Back exits the player. A restored manual favourite can be reconnected by editing its address.

## Protecting favourites

The local library uses atomic writes and retains the previous readable version. On startup, the app checks the primary, previous and legacy library files. Legacy manual channels retain their UUID and order. tvOS can reclaim cached files, and deleting the app can remove all local state. Keep an independent backup for recovery. [Apple tvOS storage guidance](https://developer.apple.com/library/archive/documentation/General/Conceptual/AppleTV_PG/)

1. Provide a private HTTPS object or WebDAV file address on storage you control. The server must accept raw JSON PUTs for export and GETs for restore. A private, expiring signed URL for the corresponding method works if the server accepts the request headers. You can enter addresses with the nearby iPhone Apple TV keyboard.
2. In Settings, enter a **new file address** and choose **Export**. The request asks the server to create the file with If-None-Match: *. Keep the object and access to its storage independently of the TV. Export again after changing favourites.
3. On the same or another Apple TV, enter a readable URL for that object, choose **Restore**, then **Merge** or **Replace favourites**. Merge appends missing entries. Replace follows the backup order. If local data is unreadable, use Replace to recover.
4. Reload the original provider catalogue to reconnect its channels. For a restored manual channel, hold Select, choose Edit and re-enter its stream address.

Backups contain ordered IDs and display names only. Use public identifiers and names for channels. The local cache also stores catalogue and configured source addresses, manual stream URLs and logo addresses. Resolved playback URLs stay out of the library. Remote services receive requests when you load feeds, logos, streams or backups. The app has no hosted storage service.

## Build and install

Open the **Build tvOS** workflow on GitHub Actions and select a successful run. Download **KoolTV-unsigned** under Artifacts and extract KoolTV.ipa. The workflow builds for an Apple TV device, checks its bundle identifier, platform, executable and unsigned status, verifies the ZIP and uploads the IPA. Sign, provision and sideload using your own Apple setup. For upgrades keep the bundle identifier com.kooltv.player and a compatible signing identity. [Build runs and downloads](https://github.com/Leo9481/KoolTV/actions/workflows/build.yml)

On macOS with Xcode, the tvOS SDK and XcodeGen installed:

~~~sh
swift test
xcodegen generate
xcodebuild -project KoolTV.xcodeproj -scheme KoolTV -configuration Release -destination 'generic/platform=tvOS' -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
~~~

Run **bash Tests/FixtureServer/test-simulator.sh** on a test Mac with an available Apple TV simulator, jq, Python 3 and OpenSSL 3. It boots the simulator, trusts a one-day localhost certificate, starts a loopback-only station, and runs the remote-navigation, synthetic live HLS and HTTPS backup tests. The test video is a generated blue frame; no third-party media or external server is required. Device checks still include signing and installation, physical remote response, licensed live streams, audio/subtitle selection, network loss and provider-specific expiry. This repository's MIT licence applies to its code. Supply your own authorized channels and artwork.
