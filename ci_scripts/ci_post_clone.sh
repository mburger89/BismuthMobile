#!/bin/sh
# Xcode Cloud clones only this repository. The app also needs the BismuthWire package from the Bismuth repository,
# which BismuthMobileKit/Package.swift looks for beside this checkout.
set -eu

bismuth="$(dirname "$CI_PRIMARY_REPOSITORY_PATH")/Bismuth"
git clone --depth 1 --filter=blob:none --sparse https://github.com/mburger89/Bismuth.git "$bismuth"
git -C "$bismuth" sparse-checkout set Packages/BismuthWire
test -f "$bismuth/Packages/BismuthWire/Package.swift"
