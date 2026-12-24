# Embel for iPhone, iPad and Mac

A native SwiftUI app for iPhone (including iPhone Duo), iPad and Mac: one app and one set of screens,
so a feature added here reaches all three. The web app and the backend live in
[mikaelcharbonneau/embel](https://github.com/mikaelcharbonneau/embel); this app uses the same Supabase
backend, and nothing in the backend was changed for it.

## What works today (first milestone)

- **Sign in** with Google, or with the email and password of an existing Embel account. The session is kept in the
  Keychain and refreshed by the Supabase SDK, so you stay signed in between launches.
- **Three tabs**: Home, Projects and Library, with a Menu button above them. They are standard tabs
  and toolbar buttons, so on iPhone Duo the system draws them down the right side of the screen:
  Menu and the screen's own buttons at the top, the tabs at the bottom.
- **Home**: describe your idea in the prompt box at the bottom (or pick an example, which fills in
  the same description as on the web). The app saves the brand and starts competitor research right
  away, as the web app's Home does.
- **Menu**: a full page with your workspace, the credits left this month and your plan (the same
  read the web app uses), your five most recent projects, and Sign out. New brand is in its bar.
- **Projects**: the brands of your current workspace, newest first, with the same visible names as
  the web app's Projects page and each brand's idea under its name, and a wide New brand button at the bottom. Pull down to refresh;
  "Show more projects" reads the next page; the Search button in the bar looks through the names already loaded.
- **Brand conversation**: open a brand to see its name and current step at the top, its conversation
  with Embel, and the open question: choose competitors and audiences (tick, then Send at the bottom),
  then a positioning and a personality (one tap). Each answer asks Embel for the next step. The bar
  shows the journey step (1 to 4) and lists the four steps.
- **Reply box**: at the bottom of a brand, type an answer in your own words or a question. The app
  saves it, asks Embel to read it, and applies Embel's answer when it settles the step by itself
  (`messages`, `advance` and `open.next` in the web app's `docs/iphone-app-access.md`). Opening a brand
  never starts AI work by itself; only something you send or tap does.
- **AI model**: Home's prompt box and the reply box offer the AI models the server lists
  (`GET /api/models`): Embel's default, then Anthropic's Claude models, with what each costs when it
  is more than a step's usual credits. The choice is remembered on the device and holds for every
  brand. The menu is hidden while Embel's default is the only model.
- **Library**: every file Embel has made for your brands, in the web app's two views ("In your
  brands" and "Everything made"), grouped by brand and by the journey's sections, with the same names
  ("Logo concept 3"). Filter by project or file type, search the names on screen, and open a file to
  see it at full size and save or share it. Pictures are read through the web app's private preview
  route and checked against the file's recorded hash before they are shown or shared.
- **Plans**: the workspace's plan and credits, and Pro or Studio through Apple's In-App Purchase. Apple
  charges before Embel hears of a purchase, so the app asks the server and the App Store first
  (`PlansModel.buy`). It buys nothing when the workspace already pays somewhere else, when another Apple
  account pays for it, when this Apple account's plan is another workspace's (the server keeps it there,
  also after it ended), or when either doesn't answer. If Apple charges for a plan that Embel can't use all
  the same (a late approval, a plan started on the website meanwhile), Plans says how to get the money back.
  Not covered: while nobody is signed in to the App Store it answers "no plan", and asks for the sign-in only
  when it charges.
- **Sign out** from the Menu.
- **iPad**: the same app with a sidebar instead of tabs, in landscape, portrait and narrow windows (see "iPad" below).
- **Mac**: the same app as a native Mac app, with the iPad's sidebar in a window, a menu bar and
  keyboard shortcuts (see "Mac" below).

Not here yet: logo previews and progress in the Projects list, liking, saving and choosing files in
Library and a file's earlier versions, stopping Embel while it works, changing an earlier answer, the
Name step and everything after it (Slogan, Identity, Assets). Those stay on the web for now.

Creating a brand needs the web app's iPhone access (embel pull request #319, `docs/iphone-app-access.md`
there) to be live on the server `EMBEL_WEB_HOST` points at (`www.embel.xyz` by default).

## Build it in Xcode

You need a Mac with **Xcode 16 or later**. Use **Xcode 27 or later** to see the app at full size on
iPhone Duo and to get the iPhone Duo simulator; with an older Xcode the app still runs on Duo, but
iOS does not let it extend under the status bar and camera.

1. Open `Embel.xcodeproj` in Xcode. The first time, Xcode downloads the one dependency
   ([supabase-swift](https://github.com/supabase/supabase-swift)); give it a minute.
2. Tell the app where Embel's Supabase project is. In `Config`, copy `Local.example.xcconfig` to
   `Local.xcconfig` and fill in two values:
   - `SUPABASE_HOST`: the project address **without** `https://`, for example
     `abcdefghijklmnop.supabase.co`.
   - `SUPABASE_PUBLISHABLE_KEY`: the publishable key (`sb_publishable_…`). It is the value the web
     app reads from `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`; you can also find both in the Supabase
     dashboard under Project Settings, API Keys.

   `Local.xcconfig` is ignored by git. Never put a secret or service-role key in it: the app only
   needs the publishable key, and everything in an app can be read by whoever installs it.
3. Choose an iPhone simulator (iPhone Duo if you have Xcode 27) and press **Run** (⌘R).

If you skip step 2 the app still builds and opens, and says "Embel is not connected yet".

To run on a real iPhone, select the Embel target, open Signing & Capabilities and choose your team.
If the bundle identifier `com.embel.ios` is taken for your team, set your own with
`EMBEL_BUNDLE_ID` in `Local.xcconfig`.

From Terminal, the same build is:

```sh
xcodebuild -project Embel.xcodeproj -scheme Embel \
  -destination 'generic/platform=iOS Simulator' build
```

## Before submitting to the App Store

Done in the app: Delete account (Menu, or the account menu on iPad), Sign in with Apple beside Google,
a privacy manifest (`Embel/PrivacyInfo.xcprivacy`), the Photos permission text, the export-compliance
answer (`ITSAppUsesNonExemptEncryption` = NO), a launch screen, and Terms, Privacy and Help links on Sign in.

Still to do outside the code:

1. **Apple Developer Program** (paid): a free Personal Team cannot submit, or sign Sign in with Apple.
   Until then, set `EMBEL_APPLE_SIGN_IN =` and `EMBEL_ENTITLEMENTS = Config/FreeTeam.entitlements` in
   `Local.xcconfig` to install on your own iPhone (Xcode 27 refuses an empty `EMBEL_ENTITLEMENTS`).
2. **Bundle id**: register `com.embel.ios` (or your own) with the Sign in with Apple capability.
3. **Supabase**: Authentication, Sign In / Providers, Apple: switch it on and add the bundle id under
   Client IDs (no secret key is needed for the app alone). Add `embel://auth-callback` to the
   Redirect URLs for Google.
4. **App Attest**: the web app lets signed-in app requests skip the bot check; replace that with App
   Attest before the app is public (web app `docs/iphone-app-access.md`).
5. **App Store Connect**: screenshots (6.9" iPhone, 13" iPad), description, support and privacy
   policy addresses (`https://www.embel.xyz/help`, `/privacy`), the App Privacy answers (email, user
   id and your brand content, linked to you, for app functionality, no tracking, matching the
   manifest), a review account with credits, and age rating.
6. **Build check**: move `ci/build.yml` to `.github/workflows/build.yml` to build every pull request
   on GitHub's Xcode 27 machines. Commit `Package.resolved` from your first local build
   (`Embel.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved`) so every build
   uses the same supabase-swift.

## How it is put together

```
Embel.xcodeproj          The project. The Embel folder is a synchronized folder: a file added on
                         disk appears in Xcode, with no project file edits.
Config/                  Build settings, Info.plist additions and your Local.xcconfig.
Embel/
  App/                   The app entry point and who is signed in (AppModel).
  Data/                  EmbelBackend (every call to Supabase), the models and the configuration.
  Design/                Tokens.swift (Embel's design tokens) and shared controls.
  Features/SignIn/       The sign-in screen.
  Features/Shell/        The tabs, the Menu page and what they share (ShellModel); the iPad
                         sidebar (PadShell, PadSidebar).
  Features/Home/         Home and its prompt box.
  Features/Brands/       The Projects list.
  Features/Conversation/ The brand conversation (Strategy and personality for now).
  Features/Library/       The Library: the list, a file's page and the pictures.
```

- **Backend.** The app talks to Supabase directly with the signed-in person's own login, so the
  database's row security decides what they can read, as it does for the web app. It reads
  `public.current_workspace`, `public.list_my_workspaces`, `projects` and `project_revisions`.
  Everything that writes or starts AI work goes through the web app's API (`Data/EmbelWebAPI.swift`),
  signed in with `Authorization: Bearer <Supabase access token>` and `X-Embel-Account`, so credits,
  limits and ownership checks stay on the server.
- **Design.** `Design/Tokens.swift` mirrors `src/styles/embel/tokens.css` in the web app's repository
  (the December 1 look):
  neutral ink accent, 6-point controls, 8-point cards, borders instead of shadows, 44-point
  targets. Text uses the system font at the nearest Dynamic Type style; bundling Geist and
  Instrument Sans is a follow-up.
- **iPhone Duo.** The app is a `TabView` whose tabs each hold a `NavigationStack`, and every bar
  button is a toolbar item with a title and a symbol. That is what lets the system present the bars
  vertically on the side of the display, as on the closed outer display. Nothing is sized to a fixed
  screen and content stays within a reading width. On the inner display, Projects is a
  two-column grid and a brand is an `ArrangementView` (iOS 27.1): the conversation beside "the brand so
  far" (the idea and the choices made at each step), arranged by the system; on the outer display it is
  the conversation alone. The Library is split the same way, with the chosen file beside the list; held
  upright, and on the outer display, a file opens as a page of its own. In Debug builds, the launch argument
  `-EmbelDebugScreen projects|library|menu|brand` opens that screen directly, for screenshots, and
  `-EmbelDebugSample YES` shows the signed-in app with made-up brands and no account (nothing in it
  can be saved or sent; a brand opened there says Embel can't be reached). See Apple's
  [Preparing your app for iPhone Duo](https://developer.apple.com/documentation/technologyoverviews/preparing-your-app-for-iphone-duo).

- **iPad.** On iPad, `AppShell` shows `PadShell` instead of the tabs: a full-height sidebar on the
  left (248 points: the Embel wordmark, the workspace, New brand, Home, Projects, Library, up to four
  recent brands, the credits left and the account with Sign out) and the chosen section beside it,
  using the same `HomeView`, `ProjectsView` and `LibraryView`. The button at the top of the sidebar
  collapses it to a 68-point rail of icons. Opening a brand narrows it to the rail by itself, and the
  conversation sits beside "the brand so far" with the step ("Step 2 of 4") in the bar; leaving the
  brand puts the sidebar back as it was. Beside the sidebar there is no Menu button, Projects is a grid
  that fills the width (three columns in landscape) and its bottom New brand button is left out. The
  screens learn they are beside the sidebar from `PadChrome` in the environment, which is absent on
  iPhone. The sidebar follows the window's width (`PadChrome.Layout`), as the web app's does:
  - **900 points and wider** (landscape): the layout above. In the Library, the chosen file opens beside
    the list; in the two narrower layouts it opens as a page of its own. With the icon rail, choosing
    Library while that page is showing returns to the list.
  - **600 to 900 points** (portrait on most iPads, a large Split View): the sidebar is always the icon
    rail. Its top button opens the full sidebar as a drawer over the section, which dims; tapping the
    dimmed part, the button again, or anything in the drawer closes it. A brand's conversation has the
    whole width, and a button in the bar opens "the brand so far" over its right side.
  - **Under 600 points, or a compact width** (Slide Over, a small Split View): no rail. Each section's
    bar starts with a Menu button that opens the same drawer, and Projects gets its bottom New brand
    button back.

  The sections are the same views in all three, so turning the iPad or resizing the window keeps the
  place and anything typed. A section that was opened stays alive behind the one on screen, so the
  Library, Styles, Plans, Deleted projects and Settings' Workspace and Usage pages read what they show
  again on every visit (`visitTask`; a plain `task` would run once). Projects shares the shell's list, which is
  read when the app opens, after changes and on a pull. Search has one button everywhere (the system's). All four orientations
  are supported on iPad. In Debug builds on iPad, `-EmbelDebugScreen menu` opens the drawer and
  `-EmbelDebugScreen panel` opens a brand with its panel showing.

- **Mac.** The same target builds a native Mac app (not Catalyst, not "Designed for iPad"): choose
  **My Mac** as the destination and press Run, or from Terminal
  `xcodebuild -project Embel.xcodeproj -scheme Embel -destination 'platform=macOS' build`. It needs
  macOS 15 or later. `AppShell` shows `MacShell`: the iPad's sidebar (`PadSidebar`, always full) as the
  window's sidebar column and one section beside it, with that section's title, search field and
  buttons in the window's toolbar. What differs from iPad:
  - **One window** (`Window` in `EmbelApp`), 900 by 600 points at least. The window's own button shows
    and hides the sidebar; there is no icon rail.
  - **Menu bar** (`EmbelCommands`): File, New Brand (⌘N); Embel, Settings… (⌘,); View, Home, Projects,
    Library, Styles (⌘1 to ⌘4) and Reload (⌘R), which stands in for pulling a list down.
  - **Return sends** a message or reply (Option-Return starts a new line).
  - **Create a custom style** takes the Styles page's place in the window instead of covering the
    screen. Other screens that cover the screen on iPhone (Delete account, Plans) are sheets.
  - **Library**: the chosen file is shown beside the list, with Save… (a Save panel) and Share.
    "Download my data" opens a Save panel; an invite link opens the Share menu.
  - **Manage subscription** opens the App Store's subscriptions page. Plans are the same In-App
    Purchases as on iPhone: the Mac app has the same bundle identifier, so in App Store Connect it is
    a macOS platform added to the same app, and a plan bought on one device is known on the others.
  - **No haptics**, and drawers do not follow a finger: they open and close with their buttons.
  - **App Attest** works on macOS 27: there the Mac app makes its key and signs its requests as an
    iPhone does (seen on a Mac with macOS 27.3), although Apple's documentation for earlier versions
    says Macs don't have it. On macOS 15 and 26 the Mac app's requests go unsigned. Before the
    server's `EMBEL_APP_ATTEST` is set to `enforce`, check that it accepts a key from a Mac build
    signed by the paid team, and decide what happens for a Mac on an older macOS.
  - **Pictures of the window** (Debug builds): `-EmbelDebugSnapshot <name>` saves the window to
    `~/Library/Containers/com.embel.ios/Data/tmp/EmbelSnapshots/<name>.png` and quits, with no
    screen-recording permission needed (`MacSnapshot`). Combine it with `-EmbelDebugSample YES` and
    `-EmbelDebugScreen <screen>`; `-EmbelDebugSnapshotWidth` and `-EmbelDebugSnapshotHeight` resize
    the window first.
  - **Permissions** are in `Config/EmbelMac.entitlements`: the App Sandbox (required by the Mac App
    Store), outgoing network, files the person picks in an Open or Save panel, and Sign in with Apple.
    Signing with a paid team needs the Mac registered in the team (Xcode offers to do it). To run
    without a team, add `EMBEL_ENTITLEMENTS[sdk=macosx*] = Config/FreeTeamMac.entitlements` and
    `EMBEL_APPLE_SIGN_IN =` to `Local.xcconfig`.

  Code that only one platform can compile goes through `Design/Platform.swift` (pictures, the
  clipboard, sharing, bar placements, covers, keyboard hints), so the screens themselves have no
  `#if`. The tabs and the Menu page are compiled for iOS only; `PadShell` too.

## Tests, and what happens when something fails

- **Run the tests** with Product, Test (Command-U) on the **Embel** scheme, or from Terminal
  (use any iPhone simulator you have installed):

  ```
  xcodebuild test -project Embel.xcodeproj -scheme Embel \
    -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
  ```

  The same tests run on the Mac app with `-destination 'platform=macOS'`.

  They are in `EmbelTests/`, written with Swift Testing. They need no account, no network and no
  `Local.xcconfig`: the web app is played by `Support/StubServer.swift`, which hands the app's own
  `EmbelWebAPI` the answers a test lists and keeps what the app sent. While tests run, the app they
  run in stays blank (`EmbelApp.hostingTests`), so nothing signs in or reads the backend.
- **What they cover**: how a request is built and what each refusal becomes; renaming, deleting and
  restoring a project when the answer is lost; what is checked before an App Store purchase, and
  recording one; reading a Library file
  against its hash; the Library list and where a file opens; the brand conversation (what the app sends
  by itself and what only after a tap); and the small rules for names, dates, attachments and custom
  styles.
  Not covered: the screens themselves, the Supabase reads in `EmbelBackend`, StoreKit and App Attest
  on a real device, and the Create a custom style model.
- **Failures.** `EmbelWebAPI` throws only `WebAPIError` (or the more specific `ProjectChangeFailure`
  and `AppleTransactionFailure`) and `CancellationError`; a screen shows the failure's `message`.
  Where the app deliberately carries on with less (credits that can't be read, a picture that won't
  load, an unsigned request), the reason is written to the log instead: open Console, choose the
  device, and filter on the subsystem `com.embel.ios` (categories `api`, `auth`, `data`,
  `purchases`, `attest`, `files`). The log names the kind of failure and the field of an answer that
  didn't fit, never what was sent or read. Use `Log` (`Data/Log.swift`), not `print` and not a bare
  `try?`, when adding such a place.

## Continue with Google

The button appears only when Google is switched on in the Supabase project (the same public
setting the web app reads). It opens Google in the system's sign-in sheet and Supabase finishes the
exchange, then returns to the app at `embel://auth-callback`.

**One-time setup:** that address must be on the project's allow-list. In the Supabase dashboard open
Authentication, URL Configuration, and add `embel://auth-callback` under Redirect URLs. Without it
Supabase sends the person to the website instead and the app's sign-in does not finish. As on the
web, someone signing in with Google for the first time gets a new Embel account.

## App Attest (proving requests come from this app)

The website protects the requests that start AI work with BotID, which an app can't pass. Instead the app
signs them with Apple App Attest (`Embel/Data/AppAttest.swift`): once per account on each install it makes a
key in the Secure Enclave, asks the server for a one-time challenge, has Apple attest the key and registers
it (`POST /api/app/attest/challenge`, then `/api/app/attest/keys`). Each request to
`/api/projects/{id}/generations` then carries `X-Embel-Attest-Key` and `X-Embel-Attest-Assertion`.

- The server decides what it requires (`EMBEL_APP_ATTEST`: `off`, `report` or `enforce`; see
  docs/iphone-app-access.md in the web app). While it is `off` the app sends requests unsigned, as before.
- App Attest doesn't work in the Simulator; there the app sends requests unsigned. Try it on the iPhone.
- No entitlement is set, so builds run from Xcode use App Attest's development environment and App Store
  builds its production one. The server accepts development keys only with
  `EMBEL_APP_ATTEST_ALLOW_DEVELOPMENT=true`, and needs the App ID `TEAMID.com.embel.ios` (your team's id)
  in `EMBEL_APP_ATTEST_APP_IDS`.
- App Attest needs a paid Apple Developer Program team. A free Personal Team build may be refused by
  Apple; the app then just sends requests unsigned.

## Things to know

- **CAPTCHA.** The web app has a Turnstile check on sign-in that is off until it is keyed
  (`docs/auth-captcha.md` in the web app's repository). Supabase applies that check to every sign-in, so once it is switched
  on, sign-in from this app will be refused until the app shows the check too. Add that before
  switching it on.
- **Email confirmation.** An account whose email address is not confirmed cannot sign in; the app
  says so.
- The build check in `ci/build.yml` is not switched on yet (see "Before submitting to the App Store").
