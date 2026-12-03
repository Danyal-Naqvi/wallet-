# Firebase Hosting for Android App Links

Deploy from this directory after signing in to Firebase:

```powershell
firebase deploy --only hosting --project expense-ai-830f5
```

`public/.well-known/assetlinks.json` declares the Android application that can
open links on `expense-ai-830f5.web.app`. It currently contains the debug-key
SHA-256 fingerprint. When creating a release build, add its SHA-256 fingerprint
as another value in `sha256_cert_fingerprints`; Android App Links accepts more
than one fingerprint.
