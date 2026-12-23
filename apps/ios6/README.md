# MacroHard Todo — iOS 6

Universal, ARMv7, iOS 6.0–10.x. This Theos application installs under `/Applications/MacroHardTodo.app`; it is separate from the Expo client. There is no account requirement. Back up `~/Library/Application Support/MacroHardTodo` before testing on a device. Never copy `secrets.json` into a shared fixture, log or package.

## Host verification

From the monorepo root, run `npm run gen:icons`, `node scripts/check-release.mjs`, then `sh apps/ios6/scripts/test-ios-host.sh` (`npm run ios6:test`). With Clang or GCC this tests the shared MHT1 vector, authenticated round trips and all calendar dates from 2024 through 2028. On macOS the same script additionally requires Xcode command line tools and Python 3. It compiles the ARC Foundation layer, runs its model, domain and storage tests and connects to a temporary authenticated WebDAV server on loopback. A Windows C-only pass does **not** certify the Foundation or UIKit layers.

For an NDK Clang driver on Windows, start a Visual Studio x64 developer PowerShell session with Git's `bin` and the LLVM `bin` directory on PATH. Use only process-local variables:

```powershell
$env:CC = 'clang'
$env:CFLAGS = '--target=x86_64-pc-windows-msvc -D_CRT_SECURE_NO_WARNINGS -Werror'
$env:MSVC_LINK = (Get-Command link.exe).Source.Replace('\','/') # MSVC, not GNU link
sh apps/ios6/scripts/test-ios-host.sh
```

Optional cross-client test: build the Ubuntu Touch host executable in Release, then run `python -B tests/native_interop.py <absolute-path-to-macrohard-todo-ut>`. This loads the **production** C99 codec, seeds the Rust daemon's loopback mock with the encrypted desktop fixture, edits a single title through the bridge, and checks the entire decrypted result. It neither reads nor writes real user data.

## Package and device checks

On macOS with Theos, `$THEOS/sdks/iPhoneOS10.3.sdk`, `ldid`, `dpkg-deb`, `xcrun` and Python 3, run `sh apps/ios6/scripts/build-ios-deb.sh`. The script validates the newly extracted package's control metadata, exact ARMv7 slice, iOS minimum load command, signing command, plist, icons, launch images, sounds and slices before moving it to `apps/ios6/packages/`. It does not install or publish anything.

Before release, verify portrait and landscape on a 3.5-inch phone, a 4-inch phone and an iPad. Exercise native back and split popover navigation, repeated Return entry, independent star/check taps, completed folding, text persistence across date selection and return, photo permissions, offline attachment preview, reminder cancellation and badges. Verify custom avatar upload and lazy fetch between two devices using a disposable WebDAV folder. Test failed TLS before explicitly opting in on a trusted network. The insecure switch removes normal server identity protection for that endpoint; MHT1 protects the JSON document, **not** binary attachments.
