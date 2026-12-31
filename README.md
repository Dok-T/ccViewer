[日本語](README.ja.md)

# CryptCloudViewer
This repository is source code of iOS app "CryptCloudViewer"
https://itunes.apple.com/us/app/cryptcloudviewer/id1458528598

## Description
This app is iOS cloud viewer on-the-fly without saving decrypted files. App supports device folders and remote storages: Google Drive, Dropbox, OneDrive, pCloud, Filen.io, Drime, OpenDrive, S3, WebDAV, SFTP and Samba. The file lists of web servers (HTTP) and the items and collections of the Internet Archive can be read, not changed. Available encryption: rclone, CarotDAV, Cryptomator and gocryptfs. Several folders can be shown as one, and large files uploaded in parts, like with the union and chunker remotes of rclone. This app can play media files with keeping encrypted. In addition, this app can play non-native media files (ex. mpeg2) with software decoder. You can edit your cloud storages: upload, make folder, rename, move, delete items.

In version 1.4.0, Chromecast support added.

In version 2.0.0, rewrite for iOS26 and broken features fix. Support OS is switched to >=iOS26. Background upload, download and cast play is available in setting menu.

## What stays on the device
Files are decrypted in memory. These parts are written to the storage of the device:

- The lists of files, with their names, sizes and dates. They are kept in the database of the app and are not part of the backups. The decrypted names of encrypted folders are sealed in it with a key in the keychain; sizes and dates are not, nor are the names inside an archive (zip, iso) that was opened. "Purge cache" does not remove the lists; deleting the location does.
- The network cache holds parts of files as the service sent them. Files of an encrypted folder stay encrypted there.
- For a location that is turned on for the Files app, iOS keeps the names of its files and copies of opened files, see "Files app".
- The photo backup keeps a list of the photos it has saved, with the names and sizes of their files.
- Temporary files: a file that you share, drag, copy to another location, cast or upload, and an extracted file of more than 16 MiB from an archive.

Thumbnails are kept encrypted, with a key in the keychain. The other parts have the protection that iOS gives to every app: with a passcode set, they cannot be read after a restart until the first unlock.

## Details of pictures and videos
Hold or swipe a picture, a video or a sound file and tap "Information" to see its format, and the camera, date and place written in it.

## Shortcuts
The Shortcuts app has the action "Save files" of this app. It uploads files to a folder of a location, creates missing folders and never replaces a file. It fails if a file could not be saved, so a shortcut that goes on to delete the originals does so only when all of them are stored. If the app has a lock, the action does not list the locations, and their name has to be typed.

"List files" gives the names of the files in a folder, and "Get file" downloads one for the next action. If the app has a lock, these two work only while it is open and unlocked. The Shortcuts app has actions of its own to compress, extract and convert files ("Make Archive", "Extract Archive", "Convert Image", "Encode Media"): put them between "Get file" and "Save files".

## Photo backup
Settings, "Photo backup" saves the photos and videos of the device to a folder of any location, encrypted folders included. It runs while the app is open, and now and then in the background when iOS gives it time. After an interruption it goes on with the next file.

- The folder and the file name can hold `{YYYY}`, `{MM}`, `{DD}`, `{hh}`, `{mm}`, `{ss}` (when the photo was taken), `{device}` and `{name}`. Missing folders are created, for example with `Photos/{YYYY}/{MM}/{DD}`. The device name is typed once, as iOS only gives apps the name "iPhone".
- The original is saved, with the film of a Live Photo, the RAW file, and the edited version as a file of its own. No file is replaced.
- You can choose photos, videos, a start date, the largest file, and Wi-Fi only.
- "Free up space" deletes photos from the device. It first looks up in the location that each of their files is there with the right size, and leaves out what this backup did not upload itself. iOS asks before it deletes and keeps the photos in "Recently Deleted" for 30 days. With iCloud Photos they are also deleted from iCloud and your other devices.

## Files app
Settings, "Files app" lists the locations that iOS can show in the Files app and in the file dialogs of other apps. Each one is off until you turn it on. Files can be opened, added, changed, renamed, moved and deleted there. iOS downloads a file when it is opened and sends the changes in the background.

- Local is in the Files app without this. Folders of other apps, Google Drive, and encrypted folders on these cannot be shown. HTTP and Internet Archive locations can be read, not changed.
- The lock of this app does not protect the locations in the Files app. iOS keeps the names of their files and copies of opened files on the device, unencrypted by this app, also for encrypted folders. When a location is turned off, iOS deletes them.
- There is no "Recently Deleted" for these locations. A deleted file can only come back if the service keeps deleted files.
- One file is transferred at a time, as iOS gives such an extension little memory.
- If a file was also changed somewhere else, nothing is replaced: your version is stored next to it under another name.

## Video
[![YouTube](https://img.youtube.com/vi/BelQr_-3t7c/maxresdefault.jpg)](https://www.youtube.com/watch?v=BelQr_-3t7c)

## How to compile
if you did not set up, run these commands.

### Prepare the Mac
Install Xcode 26.6, open Terminal and install the iOS platform:
```bash
sudo xcode-select -s /Applications/Xcode.app
sudo xcodebuild -license accept
sudo xcodebuild -runFirstLaunch
xcodebuild -downloadPlatform iOS
```
Install [Homebrew](https://brew.sh), then:
```bash
brew install cmake pkgconf
```

### Prepare submodules
```bash
cd ccViewer
git submodule update --init --recursive
```
```bash
cd library
./build.sh
```

### Prepare dependencies

```bash
./chromecast.sh
cd work
./clone.sh
./apply_patch.sh
./build.sh
```

### Open with Xcode and compile
1. open workspace "CryptCloudViewer.xcworkspace"
2. select scheme "CryptCloudViewer" and build

To use Google Drive, Dropbox, OneDrive, pCloud, Drime and Chromecast, the app needs your own client IDs. Make a file `CryptCloudViewer/Secret.local.xcconfig` and set there the names listed in `CryptCloudViewer/CryptCloudViewer/Secret.xcconfig`, for example:

```
DROPBOX_CLIENT_ID = your_client_id
DROPBOX_CALLBACK_SCHEME = db-your_client_id
```

git ignores this file. Do not write keys to the other files, they would be published with your next push.

## Install without the App Store
Every push that builds makes a release with an unsigned IPA, for iPhone, iPad and Macs with Apple silicon. Download `ccViewer-<version>-unsigned.ipa` from the Releases page. Releases made from a branch other than `master` are marked as pre-releases.

The file has to be signed with your own Apple ID by a sideloading tool, for example [Sideloadly](https://sideloadly.io/) (iPhone, iPad, Mac with Apple silicon) or [AltStore](https://altstore.io/) (iPhone, iPad). With a free Apple ID, an app runs for 7 days before it has to be signed again, and a device can hold 3 such apps.

The Files app shows the locations of the app through an extension, which needs an App ID of its own and an app group. If the sideloading tool removes the extension or does not register the group, "Files app" in the settings does not work, and the rest of the app does. This has not been tested with these tools yet.

What does not work in this file:

- Google Drive, Dropbox, OneDrive, pCloud, Drime and Chromecast. They need keys of the developer, which are not in this repository. Build the app with your own keys to use them, see "Open with Xcode and compile".
- iCloud sync of playback positions and playlists. It needs the iCloud container of the developer.

## simulator build
`make build-simulator` builds the app for the iOS Simulator from a prepared workspace. The repository native libraries (`library/install`, `ffmpeg.a`) are device-only, so this target does not build from the repository root. It syncs the current app, framework, and project sources into a prepared workspace that already holds simulator-compatible native libraries, then runs an ad-hoc signed Debug build for the host architecture.

Prerequisite: the simulator-compatible native libraries are already built into the prepared workspace. Build them there with `library/build_simulator.sh` and `work/build_simulator.sh`. The target fails if the prepared workspace is missing.

```bash
make build-simulator
```

The workspace and derived-data paths default to `/tmp/CryptCloudViewer-simulator` and `/tmp/CryptCloudViewer-simulator-build`. Override them on the command line:

```bash
make build-simulator SIM_WORKSPACE=/path/to/prepared SIM_DERIVED_DATA=/path/to/derived-data
```

The sync skips `library/`, `work/`, and every `ffmpeg.a` so the prepared simulator libraries are preserved. The target builds only. It does not install or launch the app.

`make deploy-simulator` installs the built app on a running simulator and launches it. Build first, then deploy:

```bash
make build-simulator
make deploy-simulator
```

The target deploys to the booted simulator by default. To target a specific device, pass its UUID:

```bash
make deploy-simulator SIM_DEVICE=A1C21420-8B18-4944-A805-CC1FE6B46ABA
```

The target fails with an actionable error if the built app is missing, so run `make build-simulator` first. It does not rebuild. It installs the existing app, then launches it with `--terminate-running-process` to replace any running instance. It never erases or resets simulator data.

## Help
https://lithium03.info/ios/ccViewer.en.html (English)

## Support / Donate

If you find CryptCloudViewer useful, Bitcoin donations are always appreciated!

* **Lightning:** `movablebull37@walletofsatoshi.com`
* **Bitcoin (On-chain):** `bc1qxezwtsucq76g7g6he3xhu7fzvhtjat6kc239qd`
* **Bitcoin (BIP47 / PayNym):** `PM8TJiQPCXVznCx3vv1k37F1TVqBhixXFUkws9L7MaB44Yp7GqZ7sXEM5Gy8rypKfVDWTyUuiQMazmsYv3LgvQsVVWM3znSuu1MS4kR4G9YmW538iF31`

