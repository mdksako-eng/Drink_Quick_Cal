# Building Drink Quick Cal for Windows

**Verdict (2026-11-18): the code is Windows-ready — this machine is not.** The
`windows/` runner is generated and tracked (18 files), and 17 of the plugins have
real Windows implementations. What is missing is the C++ toolchain.

## Requirements

- Flutter stable (`enable-windows-desktop` is already on)
- **Visual Studio 2022 with "Desktop development with C++"** — Build Tools are
  enough; the full IDE is not. Roughly 7–10 GB.
- `flutter doctor` must report `[√] Visual Studio - develop Windows apps`.
  Today it reports `[X] … not installed`.

## Build

```powershell
flutter build windows --release
# output: build\windows\x64\runner\Release\
```

Ship the **whole `Release` folder** (`.exe` + `flutter_windows.dll` + `data\`),
not the `.exe` on its own. The exe is unsigned, so SmartScreen will warn once.

## Or let CI build it (no toolchain, no disk)

`.github/workflows/windows-release.yml` — GitHub → Actions → *Windows desktop
build* → **Run workflow**. Produces `drink-quick-cal-windows-x64.zip` as an
artifact. Triggers manually and on `v*` tags only, because a Windows runner
bills 2× minutes on a private repo.

## What works on Windows

Every plugin with a Windows implementation, confirmed from
`.flutter-plugins-dependencies`: `printing` (PDF/receipts), `flutter_tts`,
`speech_to_text_windows`, `flutter_secure_storage_windows`, `local_auth_windows`,
`share_plus`, `url_launcher_windows`, `open_file_windows`,
`path_provider_windows`, `shared_preferences_windows`, `connectivity_plus`,
`device_info_plus`, `image_picker_windows`, `permission_handler_windows`,
`print_bluetooth_thermal`, `app_links`. Excel and CSV export are pure Dart.

## What does not, and what was done about it

| Plugin | Windows | Handling |
|---|---|---|
| `mobile_scanner` | none | No camera backend. Both scanner screens already had an `errorBuilder`, so they show their normal camera-error state. A USB/Bluetooth scanner that behaves as a keyboard still works wherever the app accepts typed input. |
| `flutter_local_notifications` | none | `os_notifications_io.dart` returns early on Windows. **This mattered:** `NotificationService.initialize()` is awaited in `main()` *before* `runApp`, so without the guard the app threw `MissingPluginException` and never started. The in-app notification centre is the channel on Windows. |
| `fluttertoast` | none | `Helpers.showToast` shows a Material `SnackBar` instead (via `scaffoldMessengerKey` in `lib/utils/app_keys.dart`), so no confirmation is silently lost. `kIsWeb` guards the check, since a browser on Windows also reports `TargetPlatform.windows` but fluttertoast does support web. |

## Why it is not built yet

- `flutter doctor`: `[X] Visual Studio - develop Windows apps — not installed`
- `vswhere.exe` is absent: no Visual Studio or Build Tools of any version
- `C:` has **3.2 GB free**; the C++ workload needs ~7–10 GB
