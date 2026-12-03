# Working on Jukebox UI

Start visual changes with a named SwiftUI preview of the screen state you want to improve. A contributor should be able to see the same problem again without an account or a remembered sequence of taps.

## Edit and inspect

1. Prepare the demo media with `python3 -B -m tools.prepare`. Open the Jukebox scheme in Xcode and the canvas for [CatalogPreview.swift](App/Acceptance/CatalogPreview.swift). **Invented catalog — memory only** opens the app shell. The shared component previews cover both appearances and large right-to-left text.
2. Choose the smallest production view that shows the issue. Supply invented inputs through its existing owners. For a shell or scroll issue, keep the surrounding navigation, mini player and scroll position in the fixture. Give loading, populated and cached refresh independent, deterministic inputs. A sleep or a slow server makes a poor loading fixture.
3. Capture the starting state. Edit, render the same preview again, and inspect the image at the same size. Xcode's preview capture is available to agents with an Xcode connection. The live canvas also supports interaction. Check that the intended edit is visible. A successful compilation alone gives no pixel or interaction evidence.
4. Exercise the variants that affect the change. For a content reveal, compare the bounds of the same artwork, labels and row in the cold and populated states. Check a warm return, Reduce Motion, and a narrow or large-text layout. Compare the real Play hit target when its visible symbol gets smaller. If a preview draws example chrome or content, label it as a design study.
5. Rebuild and relaunch for type or initializer changes, stored state, launch logic, assets, or persistence. Use the normal app and the relevant UI or device checks for navigation restoration, keyboard and audio routes, physical scroll performance, and release verification. A queue restoration check starts in a fresh process.

## Keep what you learn

In a UI pull request, name the fixture, the before-and-after observation, and the check that established it. When a finding applies to another screen, update the shared preview or add a regression assertion near its owner. For example, playlist skeletons can use the same row insets and cover slot as a real track, with a cold and populated capture proving the alignment. Check the trailing duration too. In the playlist study, the covers stayed in place while a leading-aligned duration moved as its text appeared. Giving the placeholder and time the same trailing alignment fixed that shift. Keep personal screenshots, media and account details out of fixtures.

Use Xcode Previews by default. If restoring an interactive position still dominates editing time, evaluate a simulator-only reload tool separately. Compare time from save to the visible edit across repeated changes, and count missed renders and lost positions before adopting it. [Working with the Xcode canvas](https://developer.apple.com/documentation/xcode/interacting-with-previews-in-the-canvas)
