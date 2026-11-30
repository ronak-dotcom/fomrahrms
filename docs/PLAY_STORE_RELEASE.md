# Releasing FOMRA HRMS on Google Play

Step by step, from a Windows or Mac computer. The app's code is ready to
build; these steps need a person with the Play account and a computer with
Android Studio.

## 1. One-time setup

### 1.1 Play developer account
- Create it at https://play.google.com/console (one-time fee of USD 25).
- Choose **Organisation** if possible (needs Fomra's D-U-N-S number). A new
  **personal** account must run a closed test with at least 12 testers for
  14 days before it can publish to production; an organisation account
  doesn't.
- For an app only Fomra's employees use, the simplest route is a **private
  app** through Managed Google Play (Play Console > Advanced settings >
  Managed Google Play): it isn't listed publicly and only Fomra's Google
  Workspace / managed accounts can install it. Otherwise publish normally;
  people need a login to use it either way.

### 1.2 Install the tools
- Android Studio: https://developer.android.com/studio (includes the Android
  SDK and Java).
- Flutter: https://docs.flutter.dev/get-started/install, the same major
  version the project uses (`flutter --version` should be 3.x or later).
- Then run `flutter doctor` and fix anything it lists under Android.

### 1.3 Create the upload key (do this once; keep it safe)
In a terminal (Windows: PowerShell):

```bash
keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

It asks for a password and your details. Then:
- Store `upload-keystore.jks` and the password somewhere safe (a password
  manager and a backup). If it is lost, Google can reset it, but it takes days.
- **Never** put it in the GitHub repository. `android/.gitignore` already
  excludes `key.properties`, `*.jks` and `*.keystore`.

### 1.4 Tell the build where the key is
Create `android/key.properties` (next to `android/build.gradle`):

```
storePassword=THE_PASSWORD
keyPassword=THE_PASSWORD
keyAlias=upload
storeFile=C:/path/to/upload-keystore.jks
```

Use forward slashes in the path, also on Windows.

## 2. Build the release file

From the project folder:

```bash
flutter pub get
```

```bash
flutter build appbundle --release
```

The file to upload is `build/app/outputs/bundle/release/app-release.aab`.

Each new upload needs a higher version number: in `pubspec.yaml` change
`version: 1.0.0+1` to `1.0.1+2`, `1.0.2+3` and so on (the number after `+`
must go up every time).

### Test on a phone first
Plug in an Android phone with USB debugging on, then:

```bash
flutter run --release
```

Check: sign in, check in with a selfie, location allowed, the "location
tracking active" notification while checked in, check out, a push
notification arriving, apply leave, open a payslip.

## 3. Play Console

### 3.1 Create the app
- App name: FOMRA HRMS. Default language English (India). App, free.
- Package name is fixed by the code: `in.fomrahousing.hrms`.
- Turn on **Play App Signing** (default) and upload the `.aab`.

### 3.2 Store listing
- Short description, for example: "Fomra's HR app: attendance, leave, payslips and approvals."
- Full description: what employees and managers can do.
- App icon 512×512 PNG, feature graphic 1024×500, at least 2 phone screenshots.
- Privacy policy URL: `https://hrms.fomrahousing.in/privacy.html`
  (publish the reviewed page first; see section 4).

### 3.3 App content (Policy > App content)
- **App access**: "All or some functionality is restricted". Give a test
  login (create a test employee account for Google's reviewer, with no real
  personal data) and say that check-in needs location and camera.
- **Ads**: no ads.
- **Content rating**: fill the questionnaire (Utility / Productivity; no
  objectionable content).
- **Target audience**: 18 and over.
- **Data safety**, answers matching the privacy policy:
  - Collected: Location (precise), Personal info (name, email, address,
    phone, other info), Financial info (bank details, salary), Photos
    (selfies), Files and docs (uploads), App activity (in-app actions),
    App info and performance (crash logs), Device or other IDs (push token).
  - Shared with third parties: No (service providers acting for Fomra don't
    count as sharing).
  - Encrypted in transit: Yes.
  - Users can request deletion: Yes (through HR; see the privacy policy).
  - Purposes: App functionality, Account management; for crash logs,
    Analytics/App functionality.
- **Foreground service declaration** (Android 14+): the app uses a
  foreground service of type *location* while an employee is checked in.
  Describe: "Records the employee's route during working hours, from
  check-in to check-out, for field-visit attendance. A persistent
  notification is shown while it runs." Attach a short screen recording of
  checking in, the notification appearing, and it disappearing at
  check-out.
- **Location permission**: the app asks for location only while in use (no
  background-location permission), so the background-location declaration
  is not needed.

### 3.4 Release
- Testing > Internal testing: add Fomra testers' emails, upload the `.aab`,
  roll out, and install from the opt-in link on a few phones.
- Then Production (or the private Managed Play release), and submit for
  review. A first review usually takes a few days.

## 4. Before submitting: the privacy policy
`docs/privacy-policy-draft.html` is a draft. Fill in the bracketed parts (date, retention
period for employment records, contact name, address, email and phone),
have it reviewed, then move it to `web/privacy.html` and publish the website. It will be at
`https://hrms.fomrahousing.in/privacy.html`.
