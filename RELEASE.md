# Releasing the app: a signed APK, and telling the shops about it

`DEPLOY.md` ships the **backend**. This file ships the **app** — which is handed out as a
direct APK download, with no store to sign it, publish it or announce it.

The app asks `GET /api/app/release` what the newest build is (see `utils/appRelease.js` and
`lib/widgets/update_notice_host.dart`); this file is how that answer gets set, and how the
file it points at gets built and signed.

---

## The one rule that cannot be undone

**Android accepts an update only when it is signed by the SAME key as the installed app.**
Lose the key and no shop can ever upgrade again — every one of them has to uninstall, losing
whatever lived only on that phone, and reinstall. So: create the key once, back it up in a
password manager *and* offline, and never let it near git.

Every build shipped **before 10 November 2026** was signed with the **debug** key
(`build.gradle.kts` fell back to it). Two consequences:

- The first properly signed release **cannot install over** those. Those shops must remove the
  app first. That is why `download.html` leads with that note, and why it is worth shipping
  that first signed build with `APP_UPDATE_MANDATORY=true` and release notes that say so.
- What they lose is only what is on the phone: the saved session (they sign in again) and any
  sale not yet synchronised. The shop's account and data stay on the server.

---

## One-time: create the release key

Prefer the script: it generates a strong password, **refuses a path under `%TEMP%`**, and writes
`android/key.properties` for you.

```powershell
powershell -ExecutionPolicy Bypass -File scripts/create_release_key.ps1 `
    -KeyDir "$env:USERPROFILE\drinkquick-keys"
```

It writes the keystore **outside the repo**, plus `PASSWORD-save-me.txt` beside it: move that
password into a password manager, copy the `.jks` to an offline backup, then delete the text file.

> **Never keep the keystore in `%TEMP%`.** Build 3 was signed from `%TEMP%\dq-key-test\`; the folder
> was cleaned, the private key was gone, and no build could upgrade the installed app again. Every
> avenue failed — profile, Temp, Recycle Bin, all git refs and tags, every release asset, Actions
> secrets (this repo has no `.github/`, so none exist). Build 4 (2026-11-27) therefore **re-keyed**,
> and every shop on build 3 must uninstall once. In-place updates work from build 4 onwards — but
> only while this key survives.

The manual equivalent, if the script is unavailable:

```powershell
cd android
keytool -genkey -v -keystore drinkquick-release.jks -keyalg RSA -keysize 2048 `
        -validity 10000 -alias drinkquick
```

Then move `drinkquick-release.jks` **out of the repo** (e.g. `C:\keys\`) and copy
`android\key.properties.example` to `android\key.properties`, filling in the passwords and the
`storeFile` path (forward slashes; a properties file treats `\` as an escape).

Both files are excluded by `android/.gitignore` **and** the root `.gitignore`. Prove it:

```powershell
git check-ignore -v android/key.properties     # must print a matching rule
git ls-files "*.jks" "*.keystore"              # must print nothing
```

### Which key signed which build

`apksigner verify --print-certs <apk>` is the only proof, and the certificate digest is public —
recorded here so a future build can be checked against it. The key itself never is.

| Build | Signer certificate SHA-256 | Note |
|---|---|---|
| v1.1.0, build 2, build 3 | `4dfea099…b604c42` (CN=Drink Quick Cal) | keystore **lost** — cannot sign again |
| build 4 onwards | `c911a03d…356a49c5f` (CN=Drink Quick Cal) | created 2026-11-27, valid to 2054-04-15 |

A build whose digest is not `c911a03d…` came from a different key and will not install over build 4.

**Build 5** (`v1.1.0-build5`, versionCode 5, 86 922 658 bytes) is signed with the same key as
build 4, so it upgrades in place. SHA-256
`A17F40E150EC87923C69344D7B71C7943E2CAC1B75FFA9F951E14A9C97D007DD` — confirmed by GitHub's
server-side digest of the uploaded asset, not only by a local hash. It went live on the shop route
on 2026-12-01 (R2 overwritten, `APP_LATEST_BUILD=5`); the Worker's own bytes were downloaded and
hashed to that value.

**Build 6** (`v1.1.0-build6`, versionCode 6, 86 939 042 bytes) — same key, in-place upgrade again.
SHA-256 `2E200D13546C011BC4AF1682A1F3A61D73B340F5EF61A3752C49AD04A38F7FF7`. It carries five
reported fixes: a manager sees and may close any ongoing shift; a shift follows the session, so
another user or another company never inherits it; the invoice renders in the light theme again
(a getter recursion used to overflow those boxes); and notifications are cleared when the company
changes.

**Uploading the asset without a new credential:** `scripts/upload_release_asset.ps1 -ReleaseId <id>`
reads the token Git Credential Manager already holds for `github.com`, inside the script (it never
appears on a command line), and posts the APK to the release. Then confirm the bytes through the
API: `GET /repos/{owner}/{repo}/releases/{id}/assets` returns a `digest`, which must equal the local
hash.

⚠️ **R2 first.** The Worker's ladder tries R2 before the release, so overwrite
`drink-quick-cal-apk/app-release.apk` **before** pointing `APP_LATEST_BUILD` at the new build. When
`wrangler` is not logged in on the machine, the dashboard's R2 object upload does the same job.

---

## Every release

1. **Bump the version** — `pubspec.yaml` `version: 1.2.0+2` **and** the matching
   `AppConstants.appVersion` / `appBuild` (`lib/utils/constants.dart`). `test/app_info_test.dart`
   fails if the two drift, and rejects a second copy of the version anywhere else in `lib/`.
2. **Run the gates**: `flutter test`, `flutter analyze lib` (0 errors), i18n parity (`EN` must
   equal `FR`).
3. **Build it**:
   ```powershell
   flutter build apk --release
   # → build\app\outputs\flutter-apk\app-release.apk   (~82 MB, ~8 min cold, ~2 min warm)
   ```
   Without `android/key.properties` this build **fails** rather than quietly signing with the
   debug key: such an APK could never be upgraded by a properly signed one, and `flutter build
   apk` does not print Gradle warnings — it prints a failure. For a throwaway test build use
   `flutter build apk --debug`, or ask for the debug key explicitly with
   `cd android; .\gradlew assembleRelease -PallowDebugSigning=true`. Never publish either.
4. **Check the signature you just made**:
   ```powershell
   & "$env:LOCALAPPDATA\Android\sdk\build-tools\<version>\apksigner.bat" verify --print-certs `
     build\app\outputs\flutter-apk\app-release.apk
   # → Signer #1 certificate DN: CN=<your key>, ...   (NOT CN=Android Debug)
   ```
5. **Hash it** — this is the number a shop can check:
   ```powershell
   Get-FileHash build\app\outputs\flutter-apk\app-release.apk -Algorithm SHA256
   ```
6. **Publish the file in BOTH places the front door looks, in this order:**
   - **R2 — this is what actually serves the download.** Overwrite the object in the
     `drink-quick-cal-apk` bucket with the new APK, named exactly `app-release.apk`. Skipping this is
     the one way to publish a build that no shop ever receives, because R2 is the ladder's first rung
     and it will keep handing out the previous build.
   - **GitHub Release — kept as the fallback.** Upload the asset named `app-release.apk` as before, and
     update `APK_RELEASE_TAG` + `APK_UPSTREAM` in `wrangler.jsonc` to the new tag, then push.

   The Worker streams whatever R2 holds at `/app-release.apk`, so a shop never sees GitHub and the
   address it holds never changes. Now set the environment on Render and deploy:

   | Variable | Value |
   |---|---|
   | `APP_LATEST_VERSION` | `1.2.0` — **without** it nothing is announced at all |
   | `APP_LATEST_BUILD` | `2` (must match `appBuild`; a rebuild with the same version is still news) |
   | `APP_APK_URL` | usually unchanged: the front-door route `https://drink-quick-cal.mbundaderick.workers.dev/app-release.apk` — the Worker streams whichever build `APK_UPSTREAM` names (step 6) |
   | `APP_APK_SHA256` | the 64-character digest from step 5 |
   | `APP_RELEASE_NOTES` | one plain sentence for the shop (max 500 characters) |
   | `APP_UPDATE_MANDATORY` | `true` only when they truly must update — "Later" still works |

The shop sees the notice a few seconds after the next app launch (or when the app is brought
back to the foreground).

**The front door is the Cloudflare Worker** (`download-page/` + `wrangler.jsonc` — see
`DOWNLOAD_PAGE.md`), not the Render instance: a free Render instance sleeps after ~15 minutes idle,
and a shop must not meet a cold start before it meets the app. The page is static; the version,
notes and hash above are not — they come from `GET /api/app/release`, so **the values in the table
reach the page through the Render deploy**, not through the page's own deployment. Until they do,
the page says so honestly ("could not reach the download server") instead of claiming no build
exists. `drinks-calculator-backend/public/download.html` still serves a copy from Render until it is
replaced by a redirect.

**`APP_APK_URL` points at the Worker's own route, not at the host that keeps the APK:**
`https://drink-quick-cal.mbundaderick.workers.dev/app-release.apk`. The Worker streams the file from
wherever it is published, so a shop never sees that address. A new release therefore updates
**`APK_UPSTREAM` in `wrangler.jsonc`** plus the version/hash/notes below — the shop-facing URL never
changes, which is what makes a link handed out once keep working.

---

## Traps worth knowing

- **A push does not deploy.** The backend change reaches Render only through a **manual**
  deploy, so the new env values take effect then — `GET /health`'s `RELEASE` marker is the
  proof, and a short poll proves nothing (one deploy here took 21m46s).
- **The app never downloads the APK itself.** It shows a dialog; the phone's browser does the
  rest. A shop with no browser-side connection simply updates later.
- **`APP_UPDATE_MANDATORY` is not a lock.** It only makes the dialog reappear after "Later" —
  deliberately, because a till must keep selling on an old build.
- **`APP_APK_URL` is one link for every shop.** Check it before deploying: a typo sends all of
  them to the wrong file. Publishing the SHA-256 is what makes that detectable.
- **The download page is deployed separately from the backend.** If Pages is connected to the
  GitHub repo, a push *does* update the page (that is the one place the rule above does not apply) —
  but the release *metadata* it displays still waits for the manual Render deploy.
- **Two places name the backend host, and only one of them fails loudly.** `download-page/index.html`
  has `API_BASE`, and `download-page/_headers` pins the same host in the CSP's `connect-src`. If the
  backend ever moves, a missed `connect-src` does not 404: the fetch is blocked, the page shows
  "could not reach the download server", and the API is perfectly fine. Change both together.
- **`logo.png` now exists three times** (`assets/icons/icon.png`,
  `drinks-calculator-backend/public/logo.png`, `download-page/logo.png`). A brand change updates all
  three, or the front door keeps the old art.
- **The download page's build used to depend on the backend's dependencies.** The repo root carries a
  `package.json` (the Render shim, whose `postinstall` installs the backend), so Cloudflare's build
  ran `npm clean-install` and pulled **177 backend packages** in order to upload four static files —
  meaning any backend dependency failure would have stopped the front door from deploying. Set the
  build variable **`SKIP_DEPENDENCY_INSTALL=1`** on the Worker to cut that link; `npx wrangler deploy`
  then fetches wrangler itself, which is all the site needs.
- **Preview URLs are off on purpose** (`preview_urls: false` in `wrangler.jsonc`). Left implicit,
  every deployed version stays reachable at its own permanent URL — and for a page whose whole job is
  telling a shop *which* build to install, a stale copy staying online is the one thing it must not
  have.
