# iPhone Duo support (short design and plan)

Approved 2026-12-14. Make Bismuth for iPhone a proper iPhone Duo app, following Apple's "Preparing your app for iPhone Duo".

## Design
- **Open, wide inner display:** chat list beside the open chat via `NavigationSplitView` (sidebar = chat list, detail = chat). Collapses to today's single stack on the outer display/closed. App navigation state (`AppState.path`, notification taps, `chatSwitched`, cold-launch reattach) keeps working in both forms.
- **Partially folded (laptop or book pose):** the chat uses `ArrangementView` (split style) so the transcript and the composer sit on either side of the fold; nothing interactive on the fold. Custom views that could cross the fold check `reservedRegions` where needed.
- **Bars:** every toolbar item has an icon and a title, semantic placements (`topBarPinnedTrailing` for Stop/Done-type items, `cancellationAction` for Cancel/Close), and `visibilityPriority` so Stop, Task card and Model stay visible and the rest overflow. Sheets keep sensible bar behaviour on the outer display.
- **Orientation:** all orientations supported on iPhone.
- **Camera:** system `UIImagePickerController` stays (it handles the Duo's cameras).
- No layout decisions from `userInterfaceIdiom`, orientation or screen size — size classes and container geometry only.

## Not in scope
Hinge-angle effects, scene accessories on the outer display, multi-window.

## Plan (one task)
1. Branch `feat/duo` in BismuthMobile. Any new logic in BismuthMobileKit with tests; `swift test` green.
2. Implement the design above.
3. Build for the iPhone Duo simulator (`iPhone Duo`, runtime iOS 27.2 iPhone19,4) and for iPhone 18 Pro.
4. With `-preview-mac`, screenshot the chat list, a chat (thinking + tool card + code), the task card sheet, model picker and settings in each pose the simulator offers (closed, open wide, open tall, tent, laptop, half-open book) and on iPhone 18 Pro; check nothing sits on the fold, is clipped or misplaced, and bars move to the side correctly. Delete screenshots after listing what was checked.
5. Commit; review; merge to main.
