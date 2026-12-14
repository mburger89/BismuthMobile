# Bismuth for iPhone

A remote for Bismuth on your Mac. The phone connects over Tailscale (TCP, one JSON message per line) and speaks the
protocol defined in the `BismuthWire` package of the Bismuth repository.

## Layout

- `project.yml`: XcodeGen description of the app. Run `xcodegen generate` to rebuild `Bismuth.xcodeproj` (committed).
- `App/`: the app target.
- `BismuthMobileKit/`: Swift package with the connection and everything the app needs that is not UI.

## Building

`BismuthMobileKit` depends on `BismuthWire`, a package inside the Bismuth repository (`Packages/BismuthWire`), by path.

**With Bismuth beside this checkout** (`~/Developer/Bismuth` and `~/Developer/BismuthMobile`) the default path
`../../Bismuth/Packages/BismuthWire` resolves and no variable is needed. Where Bismuth lives elsewhere, or on a branch of it that
is not checked out there, point `BISMUTH_WIRE_PATH` at the package in your Bismuth checkout:

    cd BismuthMobileKit && BISMUTH_WIRE_PATH=<your Bismuth checkout>/Packages/BismuthWire swift test
    BISMUTH_WIRE_PATH=<your Bismuth checkout>/Packages/BismuthWire xcodebuild -project Bismuth.xcodeproj \
        -scheme Bismuth -destination 'generic/platform=iOS Simulator' build

To use Xcode, start it from a terminal with the same variable set:
`BISMUTH_WIRE_PATH=... open Bismuth.xcodeproj`.

With the default path, plain commands work:

    cd BismuthMobileKit && swift test
    xcodebuild -project Bismuth.xcodeproj -scheme Bismuth -destination 'generic/platform=iOS Simulator' build

## Live test against a Mac

`BismuthMobileKit/Tests/BismuthMobileKitTests/LiveMacTests.swift` pairs with a running Bismuth and exercises it end to end.
It is skipped unless `BISMUTH_E2E_DIR` is set, and is driven by `LivePhoneEndToEndTests` in the Bismuth repository, which
writes the pairing link into that folder. See `docs/phone-followups.md` in Bismuth for how the pair is run.

## iPhone Duo

The app follows Apple's "Preparing your app for iPhone Duo": the chat list and the open chat sit side by side in a split view
when the window is wide (collapsing to a stack on the outer display), the composer and transcript use an overlay
arrangement view so they sit on either side of the fold when the Duo is partly folded, and toolbar items carry an icon, a title, a
semantic placement and a visibility priority so the vertical bars keep Task card, Model and Stop in view. Duo-only SwiftUI
APIs (iOS 27.0/27.1) are wrapped in `App/DuoSupport.swift`; the app still deploys to iOS 26.

The simulator has no command line control for the Duo's pose: `simctl` has no pose, hinge or fold command, and Device Hub's
menus offer none either. Launched from the command line the Duo stays closed, so only the outer display can be driven and
checked by script. Check these by hand in Device Hub (open the pose controls for the iPhone Duo simulator), with
`-preview-mac` and the `-preview-screen` values `list`, `chat-code`, `chat-running`, `task`, `models`, `settings`:

- Open, wide (landscape) and open, tall (portrait): chat list beside the chat on the wide inner display, selection
  highlighted, the toolbar vertical on the chat column's side, no horizontal scrolling.
- Partly folded, laptop and book poses: transcript above (or left of) the fold, composer below (or right of) it, nothing
  interactive on the fold, the keyboard still shows the composer.
- Tent pose and rotating in every pose, including the notification tap, new chat and `chatSwitched` flows on the wide layout.
- Sheets (Task card, Model, Settings, Edit message) on the inner display: toolbar placement follows the sheet's placement.
- Dynamic Type at the largest accessibility size and VoiceOver reading the toolbar items by their titles.
