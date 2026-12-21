# Community Game Hub launcher auto-update manifest

Host this JSON file over HTTPS and set its URL in the launcher Settings tab. The launcher defaults to the RIFT LINK GitHub Pages URL used for this project.

Required manifest shape:
```json
{
  "product": "Community Game Hub",
  "version": "1.2.4",
  "minimumVersion": "1.2.0",
  "channel": "stable",
  "platform": "windows",
  "mandatory": false,
  "downloadUrl": "https://github.com/BigHazi/rift-link-updates/releases/download/v1.2.4/CommunityGameHub_1.2.4.zip",
  "sha256": "64_HEX_CHARACTERS_FROM_THE_RELEASE_ZIP"
}
```

The download must be a ZIP containing one application folder with `CommunityGameHub.ps1` and `Start-CommunityGameHub.bat`. The launcher downloads the ZIP, verifies its SHA-256, finds the launcher script in the archive, stages it, and applies it after the running launcher exits. A temporary backup is restored if copying the new files fails.

The manifest itself must be trusted and served over HTTPS. SHA-256 detects package mismatch but is not a publisher signature.
