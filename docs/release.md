# Prepare a macOS release

Use [build.sh](../build.sh) for local development. The separate [release script](../release.sh) uploads a signed ZIP to Apple only when you supply `--notarize`. It never publishes a GitHub release.

## Rehearse without an Apple account

The first source build downloads the architecture-specific CPython archive pinned in [Runtime/build.sh](../Runtime/build.sh). Each build verifies its digest. Review both architecture digests, included modules and notices when updating Python.

Run `bash release.sh --check` from the repository root. It builds a fresh ad hoc app for the current architecture, verifies nested signatures and compares the packaged app and widget versions and build numbers. It stops before Developer ID signing and creates no distribution ZIP.

## Before signing

This project targets direct downloads outside the Mac App Store. Confirm [Apple Developer Program membership](https://developer.apple.com/programs/) for the distributing team. Only the maintainer needs a signing identity. Confirm the intended public signer name, bundle identifiers, redistribution rights and license terms before the first release.


- Use a clean, reviewed checkout on a trusted Mac. Run the [development checks](../README.md#development) and `bash Tests/test_release.sh`. The release test uses mock tools and needs no account.
- Confirm that both Info.plists have the intended bundle IDs, matching versions and a new build number. Build on each architecture you intend to support.
- Install a **Developer ID Application** certificate with its private key in Keychain. An existing identity for another Mac app can be used if it belongs to the same distributing team. Check the exact name locally with `security find-identity -v -p codesigning`.
- Use a matching team’s existing notarytool Keychain profile or create one interactively with `xcrun notarytool store-credentials "ai-model-meter"`. Keep credentials and signing keys out of the repository and terminal history. See [Apple’s notarization guide](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).

Check that `xcrun --find notarytool` and `xcrun --find stapler` succeed. Verify the selected profile with `xcrun notarytool history --keychain-profile "ai-model-meter" >/dev/null`. Substitute your existing profile name if different. A missing Keychain item calls for profile setup, not a new certificate.

## Sign and submit

Check both example names with your local values. Run this from the repository root only when ready to submit to Apple.

```sh
export APPLE_SIGNING_IDENTITY='Developer ID Application: Your Name (TEAMID)'
export APPLE_NOTARY_PROFILE='ai-model-meter'
bash release.sh --notarize
```

Each run uses a new directory under `build/release.*`. The script signs the widget with its sandbox entitlements, then the embedded libraries, MeterHelper and the containing app. Both use hardened runtime and secure timestamps. After Apple accepts the submission, the script staples and validates the ticket, checks the signature and Gatekeeper assessment, and prints the final ZIP path and SHA-256 digest.

Only distribute **AI-Model-Meter-ARCH.zip** from a successful run. The intermediate `submission.zip` has no stapled ticket. If Apple rejects a submission, check the run’s `notary.json` and request details with `xcrun notarytool log SUBMISSION_ID --keychain-profile "$APPLE_NOTARY_PROFILE"`. A 30-minute wait timeout does not cancel Apple’s processing. Check the submission before retrying.

## Check the downloaded build

Test the exact archive on a second Mac with normal Gatekeeper settings. Confirm the app opens, the signed-in CLI refreshes, both widget sizes display data and signing out clears the readings. Follow the [download steps](../README.md#install) on a Mac without developer tools or Homebrew. Python ships inside the app. Provider clients and accounts remain separate.


## Publish after acceptance

- Extract the final ZIP in an empty folder and rerun `xcrun stapler validate "AI Model Meter.app"` and `spctl --assess --type execute --verbose "AI Model Meter.app"`. Keep the archive unchanged.
- Check a clean user account, upgrades from the previous app name, optional dashboard setup and uninstall. Confirm launch and refresh never request Command Line Tools. Test the optional Brave launcher migration and updated Claude status line command.
- After release approval, tag the tested commit. Attach only the verified ZIP for each tested architecture. Include the version, build, SHA-256 per file, macOS minimum, runtime dependencies, [setup instructions](../README.md#install) and known limitations. Verify the downloaded bytes against the original digest.
- If a download fails verification, withdraw the affected asset, notify users and investigate before issuing a new build. Never recommend disabling Gatekeeper.
