Edges Custom App - iOS Xcode project

To create an unsigned IPA on a Mac:
1. Install Xcode and select its command-line tools.
2. Open Terminal in this folder.
3. Run: ./build-ipa.sh
4. Find EdgesCustomApp-unsigned.ipa in this folder.
5. Sign using a compatible Apple certificate and provisioning profile.

If you prefer Xcode's signing/export workflow, open EdgesCustomApp.xcodeproj, configure Signing & Capabilities, select Any iOS Device, and use Product > Archive.

An unsigned IPA cannot be installed directly on an iPhone. The project has not been compiled or tested in this environment.
