# Changelog

All notable changes to aMule Remote. The same notes appear in the [GitHub Releases](https://github.com/sidimam/AmuleRemote/releases), in the App Store "What's New" of every platform, in the [wiki → Features](https://github.com/sidimam/AmuleRemote/wiki/Features) and in the [Homebrew tap](https://github.com/sidimam/homebrew-tap).

## 1.5.8 (build 39) — 2026-12-22

Same look as aMule's web interface on every platform, plus two fixes. iOS, macOS, visionOS and tvOS.

- **Release** (2026-12-22). Request: «pubblica su App Store tutte le nuove build e allinea GitHub e wiki, DMG e documentazione». 1.5.7 build 37 had been approved on iOS and visionOS, so 1.5.8 is a new version everywhere (macOS and tvOS come from 1.5.5). Build 39 on every target in `project.yml` (regenerated project); build 38 is not used.

- **Aligned with the web interface** (2026-12-22). Request: «la versione per macOS non è allineata graficamente alle versioni web… vedi se sono allineate graficamente con le categorie».
  - **What:** one shared style file, `WebStyle.swift`, with the colours of the web theme.
    - Sections: the coloured tiles of the web menu in the Mac, iPad and Vision Pro sidebars and in *More*.
    - Transfers: category tabs («All · Movies · Music…») with the number of files, status as a coloured pill, category with the colour chosen in aMule, blue bar with the percentage inside. Mac: new column order and the category changes from a menu in the row.
    - Search: «Queued» and «Downloaded» pills instead of red and green names, category in every row (Mac: menu and download button in the row).
    - Apple TV: tabs, pills and *Category…* in the download dialog. Apple Watch: status pill and category.
    - With the original green icon, buttons and links are now blue as on the web (explained behind the (i) in *Appearance*).
  - **Fixed along the way:** category colours were read with red and blue swapped (aMule sends 0x00BBGGRR); the preferences of the previous server stayed loaded after switching server; on iPad in dark mode the tiles in the sidebar faded into the glass; on Vision Pro inactive tabs, bar tracks, network dots and row details were hard to see; priorities, connection status, download age and server users stayed in Italian in the other languages.
  - **DMG and Homebrew only:** the app now gets the current macOS look (Swift Package Manager marked it as built with the macOS 14 SDK, so it kept the old window style, unlike the App Store build), and covers and ratings also arrive when the server is set by name instead of IP address (plain HTTP was blocked). Checked: update from 1.5.5 keeps opening its window.
  - **Files:** `Sources/AmuleRemote/WebStyle.swift` (new), `AppState.swift` (`loadCategories()`, Watch snapshot), `Models.swift`, `IconColor.swift`, `App.swift`, `DownloadsView.swift`, `SearchView.swift`, `PrefsView.swift`, `MacSettingsView.swift`, `DemoMode.swift`, `iOS/*`, `TV/*`, `Watch/WatchApp.swift`, `Localizable.xcstrings`, `project.yml`.
  - **Tested:** demo mode. Mac: Transfers, Search, aMule settings. iPhone 18 Pro: Transfers, Search, More. iPad Pro 13": Transfers, Search, More, Servers, light and dark, Italian and English; category filter and category change from the row menu (the counts follow). Apple TV 4K: Transfers and Search. Apple Vision Pro: Transfers. Apple Watch Series 12: summary and downloads. Not tested against a real server.

- **Poster sheet stays open during a search** (2026-12-21). Report: tapping a poster while a search is still running made the poster and plot «flip», appearing and disappearing as if the page kept refreshing, more stable once the search reached 100% (iPhone). Cause: the sheet was attached to the result row. While a search runs the rows re-sort at every update; the tapped row left and re-entered the visible part of the list, and each time it came back its sheet was presented again (or it vanished). Fix: the sheet is now presented by the search view itself (`infoSheetHost()` with an `openInfo` environment action in `ExtraInfo.swift`); posters and the blue (i) «Already downloaded» call it, and keep their own sheet only where no host exists. Applied to the iPhone/iPad/Vision search and to the Mac search. Testing aids: the demo search now arrives in steps over about 18 s with changing sources (like a real one), `-demoBigSearch` adds 60 results, and `scripts/mock_amule_info.py` is a local fake amule-info service (`-demo -infoService http://127.0.0.1:8799/info -infoPassword prova`). Tested on the iPhone 18 Pro simulator: without the fix the sheet did not stay open while the 70 results re-sorted; with the fix 30 screenshots over 9 s show the same sheet until the search ended, and a tap after the end opens the right title. Mac, Apple TV and Vision Pro compile. Files: `Sources/AmuleRemote/ExtraInfo.swift`, `SearchView.swift`, `DemoMode.swift`, `iOS/iOSSearchView.swift`, `scripts/mock_amule_info.py`. Not released yet.

- **Deleting a profile is permanent** (2026-12-21). Report: «se io cancello il profilo e chiudo l'app (almeno su ios), al riaprire dell'app trova ancora il profilo e mi chiede la password». Cause: deleting a profile left its host and port in the connection fields (saved in UserDefaults), and at the next launch the old migration from pre-profile builds turned that host back into a profile, now without a password. Fix: (1) when the deleted profile is the current server, the app disconnects from it and switches to the new default profile or, if none is left, clears host, password and the profile shared with the extensions; (2) the migration runs only when profiles were never saved (`ProfileStore.everSaved`), not when the saved list is empty. Files: `Sources/AmuleRemote/AppState.swift`, `Profiles.swift`, `Keychain.swift` (`deleteSharedProfile()`). Tested on the iPhone 18 Pro simulator (iOS 27.2): delete the only profile → close → reopen: empty fields, `serverProfiles = []`, `host = ""`; two profiles, delete the current one → the app switches to the other, which is the only one after a relaunch; pre-profile data (host and no saved list) still becomes a profile. Mac, Apple TV, Vision Pro and Watch targets compile; not run on the Mac (the debug build would share the installed app's settings). Not released yet.

## 1.5.7 (build 37) — 2026-12-21

*More* on iPad laid out like Settings on iPadOS. iOS and visionOS only.

- **Release** (2026-12-21). Request: «Sì, sostituisci» (replace build 35 in review with the fix). Build 36 (still 1.5.6) was uploaded for visionOS, but iOS refused it (altool 90186/90062): Apple had approved 1.5.6 build 35 on iOS in the meantime, so it went out with the faulty iPad layout. Hence version 1.5.7, build 37 on every target in `project.yml` (regenerated project), uploaded for iOS and visionOS only (`build_store.sh 37 "ios vision"`). iOS: new 1.5.7 version. visionOS: the 1.5.6 submission (still waiting) was cancelled and the version renamed 1.5.7 (build 36 stays unused). macOS and tvOS stay on 1.5.5 (33). No new DMG. Generic "What's New".

- **More on iPad: two fixed columns, like Settings** (2026-12-21). Request: «l'interfaccia di iPad è fatta male: appare la colonna a scomparsa delle impostazioni ma le impostazioni sono "dietro". La colonna delle impostazioni deve essere come quella di Unraid Drive o impostazioni di iPhone».
  - **What:** in 1.5.6 *More* used a third column; in portrait iPadOS turns it into a hiding panel over the page. Now, as in Settings on iPadOS and in Unraid Drive, choosing *More* switches the sidebar itself to the topics (back button «‹» to the app's sections, returning to the section used before), always visible, with no button to hide it; the topic page is on the right with its drill-down. Same on Apple Vision Pro and the open iPhone Duo. iPhone unchanged.
  - **Files:** `iOS/iOSAdaptiveLayout.swift` (`iOSSplitLayout`: two-column split, a navigation stack in the sidebar with the topics pushed on *More*, sidebar toggle removed there).
  - **Tested:** demo mode. iPad Pro 13" portrait and landscape: topics + Connection, General → Language list, Statistics, «‹» back to Transfers with the status bar, *More* again from the sidebar. Apple Vision Pro: two columns with «‹». iPhone Duo open: two columns. iPhone 18 Pro: topic list as before.

## 1.5.6 (build 35) — 2026-12-19

Approved on iOS on 2026-12-21; on visionOS replaced by 1.5.7 before review. *More* organised like the Settings app on iPhone, iPad and Apple Vision Pro. iOS and visionOS only.

- **More organised like Settings** (2026-12-19). Request: «su iOS per iPhone deve essere come le impostazioni di iOS in un iPhone. Argomenti e poi si entra dentro… drill-down… per iPad invece si inizia come le impostazioni di iPad cioè a colonne», then «alla fine pubblica».
  - **What:** new `iOS/iOSSettings.swift`. *More* is now a list of topics with coloured icons, like Settings: the server card at the top (connection details, *Test connection*, *Disconnect*), Statistics, Server log, Test connection, Server lists, Server profiles, General (language, go offline after inactivity), Appearance (theme, app colour), Notifications, iCloud, Face ID, About. Rows show the current value on the right (Appearance *System*, iCloud *On/Off*…). Each topic opens its page, and choices (language, theme, timeout, active profile) open their own list of options with a check mark. The (i) explanations moved to the page they belong to. iPhone (and the closed iPhone Duo): drill-down in one stack. iPad, Apple Vision Pro and the open iPhone Duo: like Settings on iPadOS, topics in a column and the topic page next to it, with the same drill-down; the app's sections stay in the sidebar (button at the top left in portrait). Mac, Apple TV and Watch unchanged. 3 new strings in all six languages.
  - **Release:** while this was being built Apple approved 1.5.5 on iOS, macOS and tvOS, so 1.5.5 was closed for new builds (altool 90186/90062 for build 34). Version 1.5.6, build 35 on every target in `project.yml`, but only iOS and visionOS uploaded (`build_store.sh 35 "ios vision"`: the kit script now takes an optional list of platforms). visionOS 1.5.5 (still waiting for review) was cancelled and renamed 1.5.6; iOS gets a new 1.5.6 version. macOS and tvOS stay on 1.5.5 (nothing changes there). No new DMG.
  - **Files:** `iOS/iOSSettings.swift` (new), `iOS/iOSMoreView.swift` (old list removed), `iOS/iOSAdaptiveLayout.swift` (three columns for *More*), `Localizable.xcstrings`, `project.yml` (+ regenerated project).
  - **Tested:** demo mode. iPhone 18 Pro: topic list, General → Language list with check mark. iPad Pro 13" portrait: topics + Connection page, General → *Go offline after inactivity* list, sidebar button → Transfers. Apple Vision Pro: topics and Connection in two columns. iPhone Duo closed: topic list.

## 1.5.5 (build 33) — 2026-12-18

Automatic download category in search. Build 33. Approved on iOS, macOS and tvOS on 2026-12-19; on visionOS it was replaced by 1.5.6 before review.

- **Release** (2026-12-18). Request: «vai subito con la 1.5.5». Version 1.5.5, build 33 on every target (`project.yml`, regenerated project). 1.5.4 build 32 was still waiting for review on iOS, macOS and visionOS: those submissions were cancelled and the versions renamed 1.5.5 (the review queue restarts); 1.5.4 on tvOS had already been approved, so tvOS gets a new 1.5.5 version. Regression tests in demo mode: iPhone 18 Pro (transfers, servers, More, search; download dialog with the automatic category, Italian and English), iPad Pro 13" (transfers, search, More with 1.5.5 (build 33)), Apple Vision Pro (transfers, search), Apple TV 4K (transfers, servers, statistics, settings; search dialog with *Scarica in Film* first), Apple Watch Series 12 (demo data), Mac (demo search). App Store: generic "What's New" in every listing language.

- **Automatic download category in search** (2026-12-18). Request: «Durante la ricerca devi associare in automatico il tipo di categoria. Quindi se è un MKV associalo ad esempio a film… ne web ne app» (the same as aMule's web interface, and the category must stay editable).
  - **What:** new `AutoCategory` in `Models.swift` picks aMule's category from the file type: audio → Music, video → Movies (TV series with S01E02/1x02 or an *amule-info* card of type series, adult with the adult words or card), ebooks/PDF → Books (Comics with comic words; cbr/cbz → Comics), rar/zip/7z → Comics only with comic words, exe/dmg/pkg/iso/apk… → Software. The category is found by name in the server's list (Film/Movies, Serie TV, Musica/Music, Libri/Books, Fumetti/Comics, Software, XXX); when it does not exist, the download stays without category as before. `AppState.downloadResult(_:category:)` uses it whenever no category is chosen (double click, *Download* button, Mac toolbar) and loads the server's categories first if needed. Download dialog on iPhone/iPad/Vision and Apple TV: *Download to Movies* first, then the other categories, then *Download without category*; Mac context menu: *Download to Movies*, and *Download to category* lists the real categories plus *No category*. Demo mode has Movies, Music, Books and Software categories. 3 new strings in all six languages.
  - **Files:** `Sources/AmuleRemote/Models.swift`, `Sources/AmuleRemote/ExtraInfo.swift` (`InfoCard.cat`), `Sources/AmuleRemote/AppState.swift`, `Sources/AmuleRemote/SearchView.swift`, `Sources/AmuleRemote/DemoMode.swift`, `iOS/iOSSearchView.swift`, `TV/TVViews.swift`, `Localizable.xcstrings`.
  - **Tested:** builds for iOS, tvOS, visionOS and macOS. Demo search on iPhone 18 Pro: .mkv → *Scarica in Film* first, .epub → *Scarica in Libri*, .mp3 in English → *Download to Musica* / *Download without category*; Apple TV 4K: .mkv dialog with *Scarica in Film* focused first; Mac: demo search starts and lists results (context menu not clicked: no UI scripting here). Not tested against the real server (needs the EC password).

## 1.5.4 (build 32) — 2026-12-18

Additional information in search (covers, ratings, "already downloaded") from the optional *amule-info* service. All platforms build 32.

- **Release** (2026-12-18). Version 1.5.4, build 32 on every target (`project.yml`, regenerated project). Privacy policy (`docs/index.html`, wiki *Privacy*) now describes the optional service and the cover images/previews loaded from public sources. Regression tests in demo mode against a local copy of the service with the real keys: iPhone 18 Pro (list sorted by rating, covers, ★ badges, detail sheet), iPad Pro 13", Apple Vision Pro, Apple TV 4K (Sort → Rating, covers and badges), Apple Watch Series 12 (starts, waits for the iPhone; no search on the Watch), Mac (Developer ID build). App Store: generic "What's New" in every listing language.

- **Additional information in search** (2026-12-18). Requests: «nell'app per iPhone, iOS, visionOS, Apple TV… tutte queste informazioni delle API» (keys kept safe on the server, not in the app); «fai anche il sorting per le stelline con il punteggio»; «iconcina con la i blu e mi dice dove si trova quel file che avevo scaricato e come l'ho rinominato»; «deve essere coerente con l'aspetto di web app… il sorting uguale».
  - **What:** new `Sources/AmuleRemote/ExtraInfo.swift`. When the *amule-info* service runs next to aMule (port 4719, path `/info`), search results show a small cover next to the name, a rating badge (★ 8.4, ★ 4.1/5, #3 in the Apple Music chart) with the same colours as aMule's web interface, and a blue (i) when the file was already downloaded (date, original name, still in the downloads folder or not, where it is now in the Radarr/Sonarr library). Tapping the cover opens a detail sheet (cover, ratings, plot, credits, 30 s preview, links; links hidden on tvOS). New sort **Giudizio** (rating), named as in the web interface: iPhone/iPad/Vision sort menu, a Mac table column, and on Apple TV a new *Sort* picker (Sources, Name, Size, Rating) that the TV search did not have before. Settings show an *Additional information* row with the service status and an (i). The app holds no sources or keys: everything comes from the service, authenticated with the SHA-256 of the EC password; without the service nothing changes. Watch: no search, nothing to add.
  - **Also:** the iOS sort menu labels are now localized (`Text(LocalizedStringKey)`); two public-domain classics added to the demo search results; test flags `-demo -demoQuery <text>` (opens a demo search) and `-infoService <url> -infoPassword <pw>` (demo mode against a test service). 22 new strings in all six languages.
  - **Files:** `Sources/AmuleRemote/ExtraInfo.swift` (new), `iOS/iOSSearchView.swift`, `iOS/iOSApp.swift`, `iOS/iOSMoreView.swift`, `Sources/AmuleRemote/SearchView.swift`, `Sources/AmuleRemote/MacSettingsView.swift`, `TV/TVViews.swift`, `Sources/AmuleRemote/AppState.swift`, `Sources/AmuleRemote/DemoMode.swift`, `Localizable.xcstrings`, `project.yml` (+ regenerated project).
  - **Tested:** builds for iOS, macOS, tvOS, visionOS and watchOS. Demo mode against a local copy of the service: iPhone 18 Pro (covers, ★ badges, sort by rating, blue (i) sheet, Wikipedia and Open Library sheets, settings row), iPad Pro 13" (list and sheet), Mac (table with covers, rating column, (i)), Vision Pro (list), Apple TV 4K (covers, badges, *Sort* → Rating, result menu → *Additional information* sheet). Not tested: clicking the Mac column header (no UI scripting here), the real server from the apps (needs the EC password; the service itself was tested on the NAS).

- **Wiki FAQ: supported aMule versions** (2026-12-12). New entry "Which aMule versions does the app work with?": tested with aMule 3.2.0 (`ngosang/amule:3.2.0-1`), and do not move the server to aMule 3.3.0 until the app supports its new External Connections login. Tested with a small program built from `ECClient.swift`, `ECPacket.swift` and `ECCodes.swift` (stats and download queue, LAN and Internet, wrong password refused). No app code changed.

## 1.5.3 (build 31) — 2026-12-06

Security update after the audit of 5 Dec 2026.

Requests: the audit's "password in plain text in UserDefaults and iCloud KVS" (high), "App Intents without authentication" (low), "EC over the Internet without TLS" (medium); Simone: «la configurazione deve essere encrypted su cartella iCloud sincronizzata + password su iCloud password». ATS stays as it is and the EC port forwarding stays open (Simone's choice, 6 Dec).
- **Passwords only in the Keychain** — `ServerProfile` keeps the password in memory but never writes it to UserDefaults or iCloud (custom `Codable`, `keepSecretsKey` only as a fallback if the Keychain refuses an item). `ProfileStore.load()` moves the plain-text passwords written by 1.5.1/1.5.2 into the Keychain ("host:port" item, synchronizable in the shared access group when iCloud sync is on) and rewrites the profiles without them. Turning iCloud sync on/off moves the items between the local and the synchronizable variant.
- **Encrypted iCloud configuration** — profiles (without passwords), default profile, deletions and app settings form one JSON document encrypted with AES-GCM 256 (`ConfigCrypto`, envelope with key fingerprint). It is written as `Config/amule-config.enc` in the app's iCloud container `iCloud.com.sdimambro.amule-remote` (watched with `NSMetadataQuery`, file coordination) and, for Apple TV (no iCloud folders on tvOS), as the same encrypted envelope in the KVS (`config.enc.v1`). The key lives in iCloud Keychain (`ConfigKeyStore`, synchronizable item in the shared group). The old plain-text KVS keys (`profiles.v1`, `credentials.v1`, `settings.v1`, `defaultProfile.v1`, `deletedProfiles.v1`) are read once for migration and deleted at the first encrypted write; devices still on 1.5.2 stop syncing until they update. If iCloud holds a configuration this device cannot open yet, nothing is overwritten and Settings shows *Waiting for iCloud Keychain* with an (i).
- **Siri and Shortcuts actions that change the server** (pause/resume all or one download, priority, clear completed, add link, eD2k connect/disconnect, Kad) and the Control Center pause/resume controls now require an unlocked device (`authenticationPolicy = .requiresAuthentication`).
- **Unencrypted connection warning** — when the host resolves to a public address (not RFC 1918, CGNAT/Tailscale, link-local, loopback, ULA, `.local`/`.lan`/`.home.arpa`/`.fritz.box` or a name without dots) the connection screen shows *Unencrypted connection* with an (i) explaining that EC is not encrypted and suggesting a VPN (iPhone/iPad/Vision Pro, Apple TV, Mac).
- New entitlements: iCloud Documents container on iOS, Mac App Store, visionOS and the Developer ID DMG (`SupportFiles/MacDirect.entitlements`, Production environment); tvOS keeps KVS only.
- Texts about where server and password are kept updated; 8 new strings in Arabic, Chinese, English, French, German, Spanish.
- Tests so far: real upgrade 1.5.2 (build of tag `v1.5.2-build29`, sync on, password in plain text) → 1.5.3 on the iPhone 18 Pro simulator: profiles in UserDefaults without password (keys `host, id, name, port, updatedAt`), password field filled from the Keychain; same check with `-seedPlaintextProfile` on Apple TV 4K and Apple Vision Pro; public host warning and its popover on iPhone, Apple TV, Vision Pro; `-cloudSelfTest` (debug) 5/5: document without password, envelope without host or password, round trip, wrong key refused, tampered envelope refused; demo on iPad Pro 13, iPhone Duo (half open), Apple TV, Apple Watch Series 12, Mac. iCloud folder and KVS cannot be tested on simulators (no iCloud account).
- Mac, real iCloud account, signed and notarized DMG build 31 (Developer ID G2, regenerated *aMule Remote Developer ID iCloud* profile with the new container): at first launch the profile saved by 1.5.2 in the old KVS keys was restored, `Config/amule-config.enc` appeared in `~/Library/Mobile Documents/iCloud~com~sdimambro~amule-remote/` (envelope v1, no host, name or password in clear), the Mac preferences hold the profile without password, the password field is filled from the Keychain, the *Unencrypted connection* row appears for the public host, and the app connects to the real amuled (eD2k HighID, Kad OK). Sync to a second device: not verified (no second device in this session).
- App Store: iOS, macOS, visionOS and tvOS build 31 uploaded and submitted on 6 Dec 2026 (waiting for review); archives checked with `codesign -d --entitlements` (iCloud Documents container on iOS, Mac and visionOS, KVS only on tvOS). Store note: generic text in every listing language.
- Mac: DMG and zip signed with the Developer ID G2 certificate, notarized and stapled (`spctl`: Notarized Developer ID); Homebrew cask `1.5.3,31`.
- Docs: README, privacy policy (`docs/index.html`, also the wiki *Privacy* page), wiki Features/Home/FAQ/Building-and-signing. Code in `902978d`.

## 1.5.2 (build 29) — 2026-11-30

Explanations behind an (i) button everywhere, up-to-date wording about where passwords are kept, new signing certificates.

### Interface
- **Explanations behind an (i) button** — every explanatory sentence and warning that used to sit in view (the walkthrough pages, section notes in Settings, Profiles, Server lists, Diagnostics, About, the connection screen, advanced preferences, the Add link sheet) now sits behind an **info.circle** button next to the title or section header: a popover on iPhone, iPad, Mac and Apple Vision Pro, an *Info* row on Apple TV that opens an alert. Only short, self-explanatory labels stay on screen, with SF Symbols icons where a row had only text.
- **Walkthrough** — each page shows an iOS 27-style icon (filled SF Symbol in white on a rounded square with the app color gradient, a bounce on every page), title and (i); the iCloud and notifications pages keep their buttons with short status labels (*Sync is on*, *No backup on iCloud*, *Notifications off*).
- **Up-to-date wording** — the connection screens (iPhone/iPad/Vision Pro and Apple TV), the settings and the walkthrough no longer say that server and password are saved in the Keychain: since 1.5.1 they live in the server profile and, with iCloud sync on, travel with it through your iCloud account.
- 15 new localized strings (Arabic, Chinese, English, French, German, Spanish).

### Signing and build
- **Mac (DMG and Homebrew) signed with the new Developer ID certificate** issued by Apple's *Developer ID Certification Authority (G2)* (expires 30 Dec 2027). The previous certificate, from the older authority, expires on 1 Feb 2027; until then two identities share the same name, so `release/build_dmg.sh` signs with the SHA-1 of the G2 certificate. The Developer ID provisioning profile (*aMule Remote Developer ID iCloud*) was regenerated on the G2 certificate.
- **Built with Xcode 27.2** (27.2 SDKs for iOS, iPadOS, watchOS, macOS, visionOS and tvOS); App Store builds signed with the renewed Apple Distribution certificate (7 Nov 2026) and regenerated App Store profiles.

### App Store
- **China mainland compliance declarations** (generative AI services, Security Assessment) completed in App Store Connect with “No”, as Apple requires from 16 Nov 2026.
- Store note: generic “We update the app regularly…” text in every listing language.

### Tests and release
- Tested on simulators (iOS/iPadOS, tvOS, visionOS, watchOS 27.2) and on the Mac: iPhone 18 Pro (first launch with walkthrough, (i) popovers, “Skip” then relaunch without walkthrough, already-configured install upgraded without walkthrough, demo sections), iPad Pro 13, iPhone Duo (closed, open, half-open), Apple Vision Pro, Apple TV 4K (walkthrough with the *Info* button, settings with *Info* rows), Apple Watch Series 12 (`-demoData`), Mac (demo window and Settings).
- Code in `30cac0d` and `ea3cae4`; tag `v1.5.2-build29`. Build 28 was uploaded for iOS and Mac only before the walkthrough icons and never submitted.
- App Store: iOS, macOS and tvOS build 29 submitted on 30 Nov 2026 (waiting for review).
- **visionOS build 30** (same code as build 29, only `CURRENT_PROJECT_VERSION` of the `AmuleRemoteVision` target raised to 30): the visionOS build 29 upload was accepted by altool but never appeared in App Store Connect (not processing, not failed), and a second upload was refused with error 90189 *Redundant Binary Upload*. Build 30 uploaded on 1 Dec 2026 (delivery f74a1958-bf41-483b-9ea2-a3fff661298c), archived with the visionOS 27.2 SDK, entitlements checked. Processed as VALID within two minutes, attached to the visionOS 1.5.2 version and submitted the same day (waiting for review). Version code in `cb38f3b`; README note on the visionOS build number in the next commit.
- Mac: DMG and zip signed with the Developer ID G2 certificate (issuer *Developer ID Certification Authority, OU=G2*), notarized and stapled; Homebrew cask `1.5.2,29` tested with `brew install --cask` before the push.

### Repository
- `CHANGELOG.md` renamed to `changelog.md`; every commit now adds its entry here. Links in the README, the site and the wiki updated.

## 1.5.1 (build 27) — 2026-11-02

### Performance
- **Much lower CPU use while the app sits idle** — with the window open on Search (hundreds of results) the Mac App Store copy of 1.5 used 15–20 % of a core. Every poll (every 3 s) republished stats, connection state and the queue even when nothing had changed, so the whole interface was recomputed: the search results were re-sorted and each row scanned the download queue. Now the polled data is published **only when it changes**, the “already in the queue” check uses a hash index, the Search views (Mac and iOS) re-sort only when results, filter or order change, and the caches on disk (first-seen dates, completed files, background snapshot) are written only when they change.
- **Adaptive refresh** — 3 s while you use the app, 6 s when it is visible but another app is in front, 20 s when no window is visible (minimized, hidden, covered; on iPhone/iPad when the app is inactive). Coming back refreshes at once. Notifications keep working, only a few seconds later.
- Measured on the Mac against a real amuled with a 597-result global search: frontmost 6.5 % → 5.0 % during the search (≈3 % once it ends), visible in the background 6.0 % → 1.7 %, hidden 4.3 % → 0.6 % (average CPU over 30 s).

### Server profiles
- **The server password now lives in the profile**, like in Unraid Drive: it is saved with the profile and, with iCloud sync on, travels with it to iPhone, iPad, Mac, Vision Pro and Apple TV (iCloud Key-Value Storage, in `profiles.v1` and in a separate `credentials.v1` map that older versions do not rewrite). The most recent change wins; a copy without a password never erases a known one. Passwords saved in the Keychain by earlier versions are **imported automatically** at the first launch (the old Keychain items stay for older versions on other devices). The Share Extension and the widgets read it from the shared current profile.

### Checks
- iPhone Duo closed: the outer display shows the whole app, with the status, the toolbar buttons and the tab bar in the right-hand band reserved by the system (Transfers, Search, Servers, More).
- Store note: generic “We update the app regularly…” text in every listing language; details only here and in the GitHub release.

## 1.5 (build 26) — 2026-10-21

### iPhone Duo and iPad
- **Hinge-aware layouts for iPhone Duo** — the app reads the hinge with `UIHingeInteraction` (iOS 27.1): half-open on a table (“mini laptop”) it shows the content above the fold and a control deck below (section switcher, status, search field, add link / pause all / resume all / connect); fully open, and on iPad, it uses a **two-column layout** with the sections in a sidebar; closed, the classic tab bar. A `-hinge closed|partial|open` launch argument forces a posture for testing, since the simulator cannot change it from the command line yet.

### New
- **Server lists (server.met)** in the settings (iPhone/iPad, Vision Pro, Mac ⌘, and Apple TV): a curated catalog of trusted sources (published on GitHub Pages, updated without new releases, bundled fallback), **custom URLs** for lists you find on the web, download and parsing done by the app (plain and gzip server.met), a **preview with selection** and import into aMule via EC, or “let the server download” for aMule hosts with web access. Sources verified on 21 Oct 2026: PeeRates, Gruk.org, server-met.de.
- **Continuity** — Handoff of the current section, search and server profile between iPhone, iPad, Mac and Vision Pro (`NSUserActivity`); the latest search is shared through iCloud and offered as a **Continue the search “…” from <device>** chip in the Search view, Apple TV included.
- **Share Extension «Add to aMule Remote»** (iOS/iPadOS and Mac App Store): share text, a URL or a web page from Notes, Safari, Messages or Mail; the extension extracts every `ed2k://` link and queues it on the current server profile, even with the app closed.
- **Control Center / Action button controls** (iOS 18+): *Pause all*, *Resume all*, *Add eD2k link*; and a **Speed widget** for the Home Screen, Lock Screen and StandBy with download/upload speed, active and queued downloads.
- **iCloud backup of the app settings** (appearance, language, offline timeout, app color) together with the server profiles, when iCloud sync is on.
- **Walkthrough only on a fresh installation** — an update of an app that already has a server configured never shows the introduction again (replay it from *About*).

### Fixes and changes
- Apple TV: generated launch screen instead of the deprecated launch image.
- 59 new localized strings in the seven languages.
- Release builds are signed per target (manual signing in the project), the extensions have their own App Store profiles. Build 25 was archived with empty entitlements for the extensions (XcodeGen regenerates an entitlements file whenever `entitlements:` has no `properties`) and was never published; build 26 is the released one.
- Known limits: the Share Extension and the widgets live in the App Store builds (the SwiftPM DMG for the Mac has no extensions); the hinge posture was verified with the forced `-hinge` modes and on the iPhone Duo simulator closed, since Xcode 27.1 offers no command-line posture control.

## 1.4.4 (build 24) — 2026-09-30

- **New app icon in Liquid Glass** — the icon is now an Icon Composer document (`Icons/AppIcon.icon`, generated by `scripts/make_icon_documents.py`): the mule is a translucent glass layer over the colored background, so iOS/iPadOS 26+, macOS 26+ (Mac App Store and DMG) and watchOS 26+ render it with depth, specular highlights and the automatic **dark**, **clear** and **tinted** variants of the system. All seven **App colors** have their own `.icon`; earlier systems keep the previous flat icon.
- **iPhone Duo** — the layouts were reviewed against the Duo's logical sizes (outer display 466×678 pt, inner display 669×951 pt): no fixed frames on iOS, tab bar and lists adapt to the near-square inner display (verified on the iPad mini simulator, the closest aspect ratio). Xcode 27.2 beta 2 ships the *iPhone Duo* device type but its iOS 27.2 runtime (24B5089g) lists it as unsupported, so the simulator cannot be created yet; the App Store builds are still made with the release Xcode 27.0.
- Store note: "Bug fixes and improvements."

## 1.4.3 (build 23) — 2026-09-16

Maintenance release built with **Xcode 27** (September 2026) and the 27.0 SDKs, published on every platform:

- **Rebuilt with the iOS 27, iPadOS 27, macOS 27, tvOS 27, visionOS 27 and watchOS 27 SDKs** and verified on the new Xcode 27 simulators: iPhone 18 Pro / 18 Pro Max, iPhone 17e, iPhone Air, iPad Pro 13-inch (M5), Apple TV 4K (3rd generation), Apple Watch Series 12, Apple Vision Pro. Demo mode, walkthrough, search, servers, statistics and settings render correctly on the new systems; no layout change was needed.
- **Notifications row**: the *ephemeral* permission state introduced by the new SDKs is now handled explicitly (shown as *Active*), so the row no longer relies on the fallback.
- **Connection code hardened for Swift 6**: the EC connection hand-shake and the *Connection test* no longer mutate captured variables from the network queue (the compiler flagged them as future errors); behaviour is unchanged.
- Xcode 27.0 ships **no iPhone Duo simulator**: the layouts remain adaptive and nothing device-specific was added.

## 1.4.2 (build 22) — 2026-09-12

Fixes found on a real Apple TV and iPhone right after 1.4.1, plus a rule for the whole app:

- **Apple TV: «Restore from iCloud» reachable with the remote** — the walkthrough's centre buttons (Restore, Turn on sync, Search again) could not be reached from the bottom navigation buttons because they were not horizontally aligned; the page, the top and the bottom bars are now focus sections and the remote lands on the main button as soon as the backup search ends.
- **Apple TV: the password field opens the keyboard** — the field shared its row with the show/hide button, so the row's select press toggled the eye icon and never opened the keyboard (nor the iPhone remote keyboard). The password field is now alone in its row, with a *Show password* row below.
- **iPhone/iPad/Vision Pro: dialogs anchored to the tapped row** — the *Download* dialog of the search results and the *Connect to…* dialog of the server list were attached to the whole list, so on iOS 26 the popover pointed at the wrong row.
- **System fonts everywhere** — every remaining fixed font size (icons, tiny badges, the walkthrough icon) now uses dynamic text styles, so the app follows the text size set on the device.
- Singular form for “Found a backup with one server profile”.

## 1.4.1 (build 21) — 2026-09-11

Same feature set as 1.4, republished on every platform with the fixes found on a real Apple TV. A new version number was needed because Apple had already approved 1.4 (build 19) on Apple TV and Apple Vision Pro before the fixed build could replace it; build 20 was never published on the stores.

- **Apple TV: iCloud sync now actually works** — the tvOS builds of 1.3 and 1.4 (build 19) were archived without code signing and therefore shipped **without the iCloud Key-Value Storage and keychain entitlements**: the walkthrough could never find a backup and *Sync profiles with iCloud* did nothing. The tvOS archive is now signed with the App Store profile at archive time and the entitlements are verified before upload.
- **Walkthrough: more patient iCloud backup search** on every platform — iCloud delivers the Key-Value store asynchronously after a first install or a reinstall; the search now waits up to about 30 seconds, reacts to the store's change notification and offers **Search again** with a hint about using the same iCloud account.
- **Apple TV: App color picker** shows each option with a dot of its own color (they were drawn in the text color).
- **Walkthrough presentation** deferred by one run-loop turn, so it cannot be dropped at launch when data is already present in the Keychain or on iCloud (reinstall).

## 1.4 (build 19) — 2026-09-11

### New
- **Guided introduction (walkthrough)** on every platform (iPhone/iPad, Mac, Apple Vision Pro, Apple TV): features, quick actions of the platform, demo mode, then an **iCloud sync** page and a **notifications** page. Replayable from *About → Show the introduction again*.
- **iCloud backup restore** from the walkthrough: an existing backup of the server profiles (one for all platforms) is found and restored on the new device, passwords included (iCloud Keychain).
- **Notifications without in-app toggles**: a single *Notifications ›* row asks the system consent or opens the system Settings (immediate or Scheduled Summary on iOS). Alerts: download started, download completed, server unreachable / reachable again, connection lost, eD2k / Kad drops and reconnections.
- **App color**: the former *Icon color* now tints buttons, links, toggles and the selected tab on every platform, Apple TV included (own picker); the icon still changes on iPhone, iPad and Vision Pro, the Dock icon on the Mac.
- **Shortcuts and Siri** on iOS/iPadOS, macOS (Mac App Store build), visionOS and tvOS, with new actions: download / upload speed, queue count, status / pause / resume / priority of a single download, remove completed, add one or more eD2k links, search, eD2k connect / disconnect, Kad start / stop. Six App Shortcuts out of the box.
- **Clipboard**: the *Add eD2k link* sheet extracts several `ed2k://` links from any pasted text, with a native **Paste** button; on the Mac it pre-fills from the clipboard and the Dock / Transfers menus gain *Add links from the Clipboard* (⇧⌘L). **Share eD2k link** from a download's context menu and from the selection bar.

### Fixes and changes
- **Apple TV keyboard**: typing with the Siri Remote or the iPhone *Apple TV Keyboard* no longer replaces the previous character or bounces the cursor (native text fields for host, port, password, link and search; the search bar became a field with a *Search* button).
- **Apple TV legibility**: the action buttons at the top of Transfers and Servers keep a readable label with the tinted look.
- Notification checks now run on fixed intervals: every 5 minutes in the foreground, about every 15 minutes in the background on iOS.
- 124 new localized strings in English, Italian, Spanish, French, German, Simplified Chinese and Arabic.
- Known limitation: the Developer ID DMG / Homebrew build is compiled with SwiftPM, which does not export App Intents metadata, so the Shortcuts actions on the Mac are available in the Mac App Store build.

## 1.3 (build 18) — 2026-09-09

### New
- **Offline mode with local cache**: after the idle period (*Go offline after inactivity*) or when the app goes to the background the connection is closed, the last data stays on screen under an *Offline* banner and the connection resumes by itself (tap, foreground, *Reconnect*, launch).
- **iCloud sync of server profiles** (opt-in): profiles via iCloud Key-Value Storage, passwords via the iCloud Keychain; *Restore N profiles from iCloud* on a new device. The DMG ships with an iCloud provisioning profile.
- **Quick actions**: app-icon menu on iPhone/iPad; Dock menu and *Transfers* menu (⌘L, ⌥⌘P, ⌥⌘R) on the Mac.
- **Apple TV app** (tvOS 17+): transfers, search, servers, statistics and settings for the Siri Remote.
- **About section** everywhere with the MIT license, wiki, *Report a problem*, source and privacy links; Mac *About* panel and Help menu.
- The project is released under the **MIT License**.

### Fixes and changes
- The "Disconnected for inactivity" bounce to the login screen is gone.
- Returning from the background no longer triggers a "Server stopped" error.
- 45 new localized strings.

## 1.2 (build 17) — 2026-09-08

- **Notifications redesigned**: master switch with permission request and test notification, toggles for completed downloads, eD2k/Kad disconnections and checks while disconnected, configurable interval; background checks on iOS.
- **Apple Vision Pro** app.
- **7 app icon colors** (light/dark/tinted) on iPhone, iPad and Vision Pro, matching Dock icon on the Mac.
- Mac app aligned with iOS/iPad (toolbars, action bar, layouts, settings rows).
- Transfers: single ✓ button with *Select* and *Remove completed*.
- Show/hide password in every password field.
- Fixes: Mac theme stuck in dark mode; searches that did not start on the first try.
- English README, wiki and store listing; more countries.

## 1.1 (build 16) — 2026-09-08

- Light / dark / system theme.
- 7 languages (English, Italian, Spanish, French, German, Simplified Chinese, Arabic with RTL layout) with an in-app selector.
- Server profiles with a default profile and quick switching.
- Face ID / Touch ID lock.
- Apple Watch app.
- Siri and Shortcuts (iOS): status, pause / resume downloads, add eD2k link.
- Clickable `ed2k://` links from Safari, Mail and other apps.
- Adaptive icon (dark and tinted variants).

## 1.0 (builds up to 15)

- First releases: transfers (queue, pause / resume / stop / delete, priority, categories, eD2k links), local and global search with filters, servers (list, connect, `server.met` update, eD2k / Kad controls), shared files and the remote `amule.conf` editor on the Mac, statistics and server log, connection test on iOS, demo mode, Keychain storage.
- From build 15 the macOS app in the Releases is Developer ID signed and notarized; Homebrew cask `sidimam/tap/amule-remote`.
