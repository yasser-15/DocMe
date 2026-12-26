# DocMe — AI Agent Guide

Personal health platform. Two Flutter apps + Django server. `docs/PLAN.md` holds the
product plan and decisions log; its Supabase and Docker sections are superseded (D11).

## Repo Layout

```
packages/
  docme_core/    domain models, repositories, HTTP API client
  docme_ui/      Liquid Glass design system, theme, shared widgets
  patient_app/   mobile app (android + ios)      ← current build target
  provider_app/  doctors' web app, installable on a desktop (web only)
backend/         Django + DRF server: accounts, doctors, reviews, appointments,
                 medicines, pharmacies, medical records, doctors' calendars, Google Business
```

`patient_app` and `provider_app` both depend on `docme_core` + `docme_ui`.
Never put app-specific UI in `docme_ui`, or domain logic in `docme_core`.

---

## CRITICAL: Liquid Glass API rules

Before writing ANY UI code, read `.agents/skills/liquid-glass-widgets/SKILL.md`.
It is the authoritative API reference. It exists because the package has several
inverted and deleted APIs that are easy to get wrong from memory.

Highest-risk traps:

- `GlassButton` takes **`onTap`**; `GlassIconButton` takes **`onPressed`**. Opposite
  conventions — do not assume consistency.
- `GlassAppBar` takes **`actions: [Widget]`**. There is **no `trailing:`** parameter.
- `GlassChip.label` is a **`String`**, not a `Widget`.
- `GlassBottomBar` was **deleted** in 1.0. Use `GlassTabBar.bottom` / `.searchable`.
- `GlassBarItem.tintColor` asserts unless you also pass
  `background: GlassBarItemBackground.separate`.
- **`GlassNavigationShell` takes only `child`, `enabled`, `effectTransition`.** The
  `swipeCommitTransition` / `verticalBarBehavior` params in upstream READMEs do **not**
  exist in 1.8.1 and will not compile.
- **Never** nest refractive glass inside refractive glass (no `GlassButton`,
  `GlassSlider`, `GlassSwitch` inside `GlassCard`/`GlassGroupedSection`).
- `cupertino_icons` 2.x is a stub — icon names live in the Flutter SDK at
  `packages/flutter/lib/src/cupertino/icons.dart`. Grep that file rather than
  guessing: there is no `pill_fill` (use `capsule_fill`) and no `rectangle_portrait`
  (use `person_crop_circle`).

## Design rules

1. **Glass is the navigation layer, content stays opaque.** `GlassAppBar`,
   `GlassTabBar`, FABs, sheets, dialogs → glass. List cells, cards, article bodies,
   media → opaque. This mirrors Apple's own iOS 26 rule.
2. Use `CupertinoApp`, **not** `MaterialApp`. The package is Material-free.
   Wrap the `Navigator` in `GlassNavigationShell` for the gel-morph transition.
3. `await LiquidGlassWidgets.initialize()` before `runApp()` or you get a white
   first-frame flash.
4. Use `GlassScaffold`, not `Scaffold`, on any screen with glass bars. It handles
   z-ordering, edge fade, safe areas, and status-bar styling.
5. Quality budget — do not use `premium` liberally:
   - `premium` → app bars, tab bars, hero surfaces only
   - `standard` → default for cards/inputs/controls
   - `minimal` → dense scrolling lists (shader-free, zero GPU cost)

---

## Toolchain

- Flutter **3.47.6** stable, Dart **3.13.5**. Do not downgrade — `liquid_glass_widgets`
  requires Flutter ≥ 3.41.
- iOS **cannot be compiled on this host** (no macOS/Xcode). Write and configure the
  iOS target; verify Android only.
- `provider_app` is web only: the Visual Studio C++ workload for a Windows build is not
  installed. Keep `liquid_glass_widgets` at the same version in every `pubspec.lock`.
- `JAVA_HOME` is **not** set system-wide. Before any Gradle command:
  `$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"` (OpenJDK 21.0.10).
- Android build config is intentionally non-default: `compileSdk 37` (permission_handler),
  `minSdk 26` (Health Connect), core library desugaring on (local notifications).
  Do not "restore" the Flutter defaults — the build will fail.

## Backend

Django REST server in `backend/`; its `README.md` covers settings, the demo data and
deployment. The app reaches it through `docme_core`'s `ApiClient`.

```powershell
.\build.ps1 server setup     # create backend/.venv, install, migrate
.\build.ps1 server demo      # demo doctors and a demo patient
.\build.ps1 server run       # http://127.0.0.1:8000, admin at /admin/, and the calendar sync
.\build.ps1 server test      # checks and tests
```

- The Android emulator reaches the server at `10.0.2.2:8000`, which is the app's default.
  A phone on USB needs `adb reverse tcp:8000 tcp:8000` and
  `--dart-define=DOCME_API_BASE_URL=http://localhost:8000`. Release builds refuse
  plain http.
- **The server is the access boundary, not the app.** Every query for a patient's data
  starts from `request.user`, and someone else's record answers 404. A new endpoint that
  returns patient data needs a test that a second patient cannot read or change it.
- Slots are checked on the server inside a transaction. Never trust a time, price or
  duration sent by the app.
- The phone's location is never sent. The server returns clinic coordinates and the app
  works out the distance.
- `docs/provider-api.md` is the agreement between `provider_app` and the server. A change
  goes into it, `docme_core` (`ProviderRepository`), the views and both fake servers.
- Doctors confirm, move and cancel visits in `provider_app`; `backend/care/provider_views.py`.
  Every query there starts from `own_provider(request)`, and another doctor's record
  answers 404. The secretary uses the doctor's account.
- Booking an office visit or a video call shares the patient's phone number with the clinic,
  which calls to confirm. A home visit takes none. It is shown only while the visit is open.
- Patients find a doctor only while `is_listed`: it turns on by itself with more than 5
  Google reviews (`google_business/listing.py`), or in the admin.
- Google's rules: never mix its rating or reviews with DocMe's, keep nothing over 30 days,
  and patients see them only while `GOOGLE_REVIEWS_PUBLIC` is on.
- Doctors' calendars (`backend/calendars/`): only the times of what is in them are stored.
  What DocMe writes there and in the feed is the patient's name, the kind of visit and the
  address of a home visit; never the problem, phone or service. DocMe decides when a visit
  is. A calendar link is typed in by strangers: fetch it only through `links.fetch`.
- `manage.py sync_calendars --watch` must run next to the server.
- Medicines and the doses a patient logs are in `backend/medicines/`, and are kept out of
  the admin on purpose. The server never returns missed doses; `MedicineController` works
  them out.
- Readings from Health Connect and Apple Health are read only and never leave the phone.
  Do not log them or send them to the server.
- Text in photos of labels and prescriptions is read on the phone (`PhotoText.kt` and
  `PhotoText.swift`), then `patient_app/lib/data/label.dart` finds the medicines. It never
  saves by itself: the user checks what was read. A medicine that is not taken every day
  must not become a daily one.
- A prescription photo only leaves the phone when the user sends an order. `PhotoText`
  makes a new JPEG first, which drops the location in the original. The server keeps it out
  of the API and deletes it when the order is over.
- Pharmacies: `manage.py import_pharmacies LAT LNG --km 10` adds real ones from
  OpenStreetMap. They cannot be ordered from until `accepts_orders` is ticked in the admin;
  tick it only for a pharmacy that agreed. `/api/pharmacies/` takes no location.
- Notifications: dose reminders are planned on the phone (`alerts.dart`, `device_alerts.dart`)
  and repeat daily without a connection. News about orders and visits is not a push: while
  one is open the phone asks the server every 15 minutes at most, through `workmanager`. Never plan
  a dose again that is already due; Android may still be about to show it.
- Calendar: confirmed visits go into a calendar of DocMe's own on the phone
  (`phone_calendar.dart`, `device_calendar.dart`), never into the user's. An entry has the
  doctor and the place only; others may see that calendar, so never add the problem, the
  specialty or the service. Each visit is added once: what the user changed or deleted there
  stays that way, but the time follows the clinic. Entries have no reminders.
- Visits on the phone: DocMe reminds itself, a day and an hour before (`alerts.dart`), and
  tells when the clinic confirms, moves or cancels. The background check asks about visits
  while one is coming and notifications are allowed or the calendar is on. A notification
  has the doctor and the time only. Never tell the same news twice.
  Plan them in UTC: Morocco moved to UTC+0 in September 2026, and phones and the
  `timezone` package learn of such changes late. Keep `timezone` and `tzdata` up to date.
- The medical file is in `backend/records/`: the patient's identity card (`MedicalFile`) and
  medical history (`HistoryEntry`), kept out of the admin on purpose. Nobody has checked the
  identity number, so never use it to find, open or share a file; a number in use answers
  409 and says nothing about the owner.
- Both sides of the identity card are read on the phone (`patient_app/lib/data/id_card.dart`)
  and the photos are never saved or sent. On a Moroccan card the document number in the code
  on the back is the serial number of the card; the number of the person comes after it.
- "Nothing added" is not "none": never write that a patient has no allergies because the
  list is empty.
- A clinic and a pharmacy see only what the patient wrote for that visit or order
  (`reason`), and nothing from the medical file. A visit needs it; an order does not. The
  problems to tap are per specialty slug in `patient_app/lib/data/problems.dart`: what
  patients say, never an illness the app suggests. A new specialty needs a list there.
- When a response changes, change `test/fake_server.dart` in `patient_app` with it: the
  app's tests run against that, not against Django.

## Verification (required before considering anything done)

Use the root task runner. This is a monorepo with four pubspecs, so `flutter`
must be invoked from inside a package directory, and Gradle needs `JAVA_HOME` set:

```powershell
.\build.ps1 check                # analyze + test the packages, then test the server
.\build.ps1 check -Package backend
.\build.ps1 check -Package docme_ui
.\build.ps1 apk                  # release APK
.\build.ps1 apk --debug          # debug APK
.\build.ps1 run                  # launch on connected device
.\build.ps1 web                  # the doctors' app, http://localhost:8080
.\build.ps1 clean -Package patient_app
```

Equivalent by hand, from the package you changed:

```powershell
$env:JAVA_HOME = "C:\Program Files\Android\Android Studio\jbr"
flutter analyze    # must be clean
flutter test       # must pass
```

Never run `flutter build` from `C:\Code\DocMe` — there is no `pubspec.yaml`
there, so it fails with "No pubspec.yaml file found".