# Here or There

**English** · [한국어](README.ko.md)

Plan a room on iPhone, iPad, or Mac. Enter its width, length, and height, move furniture around, and switch between a 3D view and a floor plan to see what fits.

[Support](SUPPORT.md#here-or-there-support) · [Report an issue](https://github.com/dusskapark/here-or-there/issues/new?template=support.yml) · [Privacy policy](PRIVACY.md#here-or-there-privacy-policy) · [Download the sample living room](https://raw.githubusercontent.com/dusskapark/here-or-there/main/examples/LivingRoom.glb)

![A sofa and a desk in the sample living room on Mac](examples/Room.png)

## Install on Mac

[Download the latest Mac DMG](https://github.com/dusskapark/here-or-there/releases/latest) · [Build and release guide (Korean)](docs/development/Mac-Release.md)

Here or There runs on Apple silicon and Intel Macs with macOS 14 or later. Open the DMG and drag **Here or There** to **Applications**. The app is signed with Developer ID and notarized by Apple. It includes the reconstruction engine and a local MCP server.

The GitHub and Mac App Store builds use the same app name and bundle ID. To switch between them, back up your projects, quit the app, and replace the existing copy. Older versions may not open newer project formats. To update the GitHub build, download the latest DMG.

## Try the sample room

1. Save the [living room model](examples/LivingRoom.glb) to your device. This fictional room contains no scans of a real home.
2. On iPhone or iPad, choose **My Spaces → Open 3D File**, select the GLB, and link it to a space. On Mac, press **⌘O** and select the file.
3. Rotate the room in **3D** and switch to **Plan** to check the gaps between pieces of furniture. Confirm the measurements in the actual room before buying furniture or starting construction.

## Edit a space and arrange furniture

Here or There uses Swift and Metal on iPhone, iPad, and Mac. Enter furniture dimensions manually or paste a product link and its specifications. You can edit and export layouts without an AI account.

### Open a space on Mac

1. Double-click a `.spatialhome` file in Finder or press **⌘O** in the app. You can also open a scan ZIP from your iPhone without extracting it. The Mac app shows progress as it aligns overlapping sections.
2. Use the space menu at the top left to switch spaces. To try another layout in the same space, click **+** above the canvas, choose a starting layout, enter a name, and click **Create Layout**. To work in a separate space, choose **Scan Results (⇧⌘N) → Add as New Space…**. This brings in the reconstructed model and photos. Your existing layouts stay in the original space.
3. In **Space Details**, choose **View items** to review photos and measurements. Mark each item as **Mine** or **Landlord**. Choose **Owner unset** to see only the items that still need an owner.
4. In **Share and export**, check the space and layout names. PNG images and GLB or USDZ models include the selected layout.

### Continue editing on another Mac

1. Press **⌘S** or choose **Share and export → Editable project → .spatialhome → Save…**. The file includes the 3D model, furniture details, and every layout in the current space. If the original scan is linked, the file also includes photos and camera data from other sections. Check the recipient before sharing it.
2. On the other Mac, install a compatible version of Here or There and double-click the file. The layouts open in a new space. Edits are saved locally on that Mac. Press **⌘S** again to save a copy of the updated project for transfer.
3. You can still open older project ZIP, JSON, and `.spatialhome` files. To share with someone using an older version, export a ZIP with the original scan or a JSON file without photos.

### Optional local MCP integration

The Mac app includes the Here or There server (v1.6.0) for the Model Context Protocol (MCP). In **Settings (⌘,)**, choose your AI client and prompt language, manage plugins, and set photo permissions. Photo sharing is off by default.

- Choose **AI → Refine Furniture with AI**, copy the prompt, and send it to the selected client. For one hour, the client can check measurements and reconstruction progress. If you enable photo sharing, it can use reduced-size images to refine furniture and save a separate copy.
- When asking the client to add furniture, name the room and a nearby item. If the app cannot confirm there is enough space to place the new piece and keep walkways clear, it saves the item in your library only.
- Use **AI → Mirror Layout** to request a live view of the Mac editor beside your chat. Switching spaces or turning off MCP ends the session.

[Open a space and refine furniture](ios/AIPlugins/plugins/here-or-there/skills/build/SKILL.md) · [Reconstruct a home](ios/AIPlugins/plugins/here-or-there/skills/reconstruct/SKILL.md) · [Create furniture with AI](ios/AIPlugins/plugins/here-or-there/skills/furniture/SKILL.md) · [Share files](ios/AIPlugins/plugins/here-or-there/skills/share/SKILL.md)

## Build from source

Run the commands below from the repository root on a Mac with Xcode, XcodeGen, uv, and CMake. The first build downloads dependencies for the bundled reconstruction engine. Xcode resolves the Swift packages. No separate web build is required.

```sh
ios/generate.sh
open ios/SpatialCapture.xcodeproj
```

- Run the Debug configuration with the `SpatialCapture` scheme for iPhone or iPad, or `SpatialCaptureMac` for Mac.
- To use the local development plugin, build and launch the Mac Debug app with the commands below. Enable MCP in Settings, connect your AI client, and start a new chat.
- The public repository excludes private scans and floor plans, signing credentials, and Firebase configuration. Debug builds send no analytics. Read the privacy notice for GitHub and development builds in [English](docs/development/Privacy.en.md) or [Korean](docs/development/Privacy.ko.md).

```sh
build="$HOME/Library/Caches/HereOrThere-LocalDebug"
xcodebuild -project ios/SpatialCapture.xcodeproj -scheme SpatialCaptureMac \
  -configuration Debug -destination 'platform=macOS' -derivedDataPath "$build" build
open "$build/Build/Products/Debug/Here or There Debug.app"
```

When you rebuild on an external drive, the ad hoc signature may change and macOS may ask for file access again. If you have a development certificate, set `TEAM_ID` to your team ID and insert `DEVELOPMENT_TEAM="$TEAM_ID" CODE_SIGN_IDENTITY="Apple Development" CODE_SIGN_STYLE=Manual` before the final `build` argument. For tests that do not require an external drive, keep the source, test data, and build directory on the internal drive.

### Local configuration

The iOS and macOS apps share the bundle ID `kr.co.metadata.hot` in `ios/project.yml`. The Mac Debug app adds `.debug` so you can install it alongside the release build. The same rules apply to public and local builds.

To sign for a physical device, set your development team in the Git-ignored `ios/project.local.yml` and run `ios/generate.sh` again. Override `HOT_BUNDLE_ID` in that file only if your team needs a different app ID.

```yaml
include:
  - path: project.yml
settings:
  base:
    DEVELOPMENT_TEAM: "YOUR_TEAM"
```

Keep personal models and scans in `private/`. Put device-specific source files and tests in `ios/Local/` and add them to targets only in your local configuration. Back these files up separately because Git cannot restore them. Keep shared features and tests in the public source tree.

### Local checks

Run the tests for either scheme in Xcode. After building the Mac Debug app, you can also run the capture validation and MCP access tests from the repository root.

```sh
python3 -B -m unittest discover -s tools -p test_verify_capture.py
python3 -B tools/test_mcp_access.py "$HOME/Library/Caches/HereOrThere-LocalDebug/Build/Products/Debug/Here or There Debug.app/Contents/Helpers/HereOrThereMCP"
```

Keep private home data and credentials out of public issues, commits, and test fixtures.

## Support

[Open a support issue](https://github.com/dusskapark/here-or-there/issues/new?template=support.yml) or email [dusskapark@gmail.com](mailto:dusskapark@gmail.com). Issues are public. Keep home photos, addresses, room scans, floor plans, and private correspondence out of issues.

## License

© 2026 JooHyung Park. The project source is available under the [MIT License](LICENSE). Third-party libraries retain their own licenses. See the open source notices in the app.
