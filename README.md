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
