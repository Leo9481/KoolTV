# KoolTV development handoff

**Historical snapshot.** The current build integrates the Kool.to Live TV add-on. See the [provider setup](../README.md#provider-setup) for current behaviour.

**2 December 2026 · Verified application revision `4e0b33e` on `main` · tvOS 17 and later**

The native Live TV player builds for Apple TV, and all seven automated tests passed. The unsigned IPA is ready for the owner to sign and sideload. A fresh installation opens in Favourites with an empty library. To watch a channel, add an authorized HTTPS stream or load a compatible JSON catalogue in Settings. [Verified source](https://github.com/Leo9481/KoolTV/tree/4e0b33e15882add0872174af8464b05b05ba6b54) · [Unsigned IPA artifact](https://github.com/Leo9481/KoolTV/actions/runs/46859663771/artifacts/15593565126) · [CI run](https://github.com/Leo9481/KoolTV/actions/runs/46859663771)

## Provider integration

Direct Kool.to integration remains blocked. Its public homepage exposes a web client and add-on hosts. The investigation did not establish permission for an independent native client to retrieve the Live TV catalogue and resolve streams. Before implementing a Kool.to adapter, obtain provider authorization and a supported specification covering stable channel IDs, authentication, playback and URL renewal. [Kool.to](https://kool.to/)

The generic provider is usable today. It accepts a versioned HTTPS JSON feed containing a provider namespace, stable channel IDs and display names. Each entry supplies either a durable stream URL or a resolver that returns a fresh URL at playback time. Country, category and logo are optional. A failed, malformed or empty refresh preserves the saved catalogue and favourites. [Feed format and setup](../README.md#provider-setup) · [Provider implementation](../Sources/Provider.swift)

## Favourites and recovery

Channel identity combines the provider namespace and channel ID. Changing a name or stream URL preserves the favourite and its order. A channel missing from a refresh remains visible as unavailable and reconnects when the same ID returns. Migration preserves the UUIDs and ordering of legacy manual channels. The store writes atomically, retains the previous readable version and reports save failures. tvOS can reclaim local cached data.

For recovery after local data loss, use the following procedure.

1. In Settings, export favourites to a new private HTTPS file address on storage you control. The server must support PUT for export and GET for restore. Retain the file independently of the Apple TV.
2. On the destination TV, enter a readable URL for that file and select **Restore**. **Merge** appends missing favourites. **Replace favourites** adopts the saved list and order.
3. Reload the provider catalogue. Re-enter stream addresses for restored manual channels. The backup carries ordered channel IDs and display names only. [Backup instructions](../README.md#protecting-favourites) · [Library schema and migration](../Sources/Library.swift) · [Storage and recovery](../Sources/Store.swift)

## Verification record

| Check | Result at the verified revision |
|---|---|
| Device build and packaging | GitHub Actions built the Release app for Apple TV on macOS, checked the bundle ID, platform, executable and unsigned status, then packaged it under `Payload/KoolTV.app`. CI downloaded the uploaded IPA and compared it byte for byte with the original. |
| Five core tests | Passed. Coverage includes invalid feeds, filtering, stable identity, missing and returning channels, favourite ordering, migration, corruption recovery, restart, failed saves, and backup merge and replace. |
| Remote navigation test | Passed on the Apple TV simulator. Directional input reached a second channel, holding Select exposed management actions, and exiting the player returned focus to that channel. |
| Playback and remote recovery test | Passed on the simulator. A local HTTPS fixture resolved a synthetic live HLS stream and AVPlayer advanced playback. A fresh library restored favourites from the remote backup and reconnected them after a catalogue refresh. |

The fixture supplies generated media. Commercial provider playback, physical remote behaviour, signing, installation, audio/subtitle selection and recovery during a real network interruption still need device verification. [Core tests](../Tests/CoreTests.swift) · [Simulator tests](../UITests) · [Build workflow](../.github/workflows/build.yml)

## Continuing the work

- **Install and check the owner’s setup.** Extract `KoolTV.ipa` from the linked artifact, then sign and sideload it using the owner’s provisioning setup. Preserve the bundle ID `com.kooltv.player` for upgrades. Test a licensed feed on the physical TV, including Back after playback, stream expiry and an interrupted connection.
- **Verify independent recovery before relying on it.** Export favourites to the intended storage service, then restore into a separate test installation. Confirm ordering and channel reconnection while retaining the original library.
- **Reproduce the build.** On macOS with Xcode, the tvOS SDK and XcodeGen, run `swift test`, then `xcodegen generate`. The README gives the device build command and simulator fixture prerequisites. If the artifact expires, rebuild the pinned revision. [Build instructions](../README.md#build-and-install) · [Changes since the original handover](https://github.com/Leo9481/KoolTV/compare/8553313...4e0b33e)
