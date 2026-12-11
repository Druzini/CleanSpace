# Widget Editing Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A pencil beside the Dock opens the Style editor; widgets live on a finer grid and can be stretched from any corner while neighbours make room; list widgets fill whatever size they're given and scroll; Arrange keeps sizes the user chose.

**Architecture:** The grid's step halves (92 → 46 pt, gap stays 16), and saved layouts migrate by doubling every cell value, so nothing moves on screen. Widget views keep branching on the old-unit size through `WidgetSize.design`. A pure `LayoutPush` resolves a drag step against a snapshot taken at drag start. `HomeStore` owns the edit session (begin/update/end/undo). A `sizeLocked` flag on `WidgetInstance` makes SmartLayout and Composer keep a widget's size.

**Tech Stack:** Swift 5.10+, SwiftUI on macOS 14+, Swift Testing (`./scripts/test.sh`, supports `--filter`), snapshot tool (`./scripts/snapshot.sh`).

**Spec:** `docs/superpowers/specs/2026-12-10-widget-editing-design.md` (Hebrew, approved 11.12.2026)

## Global Constraints

- Step 46 pt, gap 16 pt, cell 30 pt: `HomeGridMetrics.cell = 30`, `gap = 16`.
- Column and row counts are always even: `2 × floor(old formula with stride 92)`, minimum 8.
- home.json `fileVersion = 3`; v2 → v3 doubles `col`, `row`, `size.w`, `size.h`, `offsetX`, `offsetY`. A v1 file runs the v1 → v2 migration, then v2 → v3.
- Built-in sizes: small 4×4, medium 8×4, large 8×8, wide 12×4, tall 4×8. Minimum widget size 4×4. Maximum is the whole grid.
- A widget is never deleted by stretching, dragging, Arrange, composition or migration.
- Content is never stretched: no `scaleEffect` for sizing, and hard clipping to the card stays.
- List sources that fetch a fixed count fetch up to 50.
- A push step takes < 4 ms on a full 36×20 grid (release build).
- Every commit message ends with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Review Focus

1. **A widget stretched to an odd size (5×7), then the screen changes:** it resolves inside the grid with no overlap. Test in Task 3.
2. **Moving to a smaller display with locked large widgets:** nothing is deleted or overlaps; sizes shrink only when the grid is smaller than the widget. Test in Task 5.
3. **Pushing at the grid edge, where a neighbour has nowhere to go:** the stretch stops at the last size that fit, with no overlap. Test in Task 3.
4. **A v1 (pre-anchor) home.json:** still loads, through v1 → v2 → v3. Test in Task 2.
5. **A photo composition with a locked 13×9 widget:** sizes are kept (shape, or fallback); otherwise the layout is unchanged. Test in Task 5.

---

### Task 1: Pencil beside the Dock opens the Style editor

**Files:**
- Modify: `Sources/CleanSpace/UI/SettingsView.swift` (`SettingsRouter`)
- Modify: `Sources/CleanSpace/UI/StylesSettings.swift` (selection follows the router)
- Modify: `Sources/CleanSpace/App/CleanSpaceApp.swift` (`AppState.openStyleEditor`)
- Modify: `Sources/CleanSpace/Dock/DockController.swift` (pencil circle; for Edge/Taskbar, a button at the bar's right end; the menu-strip geometry starts after it)
- Modify: `Sources/CleanSpace/Dock/AppMenuStrip.swift` (if its x origin comes from the Dock frame)
- Test: `Tests/CleanSpaceTests/StyleTests.swift`

**Interfaces:**
- Produces: `SettingsRouter.openStyle(_ id: String)`, which sets `pane = .styles` and `@Published var styleID: String?`. `AppState.openStyleEditor()` calls `SettingsRouter.shared.openStyle(styles.activeID)` and then `openSettings()`.

- [ ] **Step 1: Write the failing test**

```swift
@Test func pencilOpensTheActiveStyleInTheEditor() {
    let router = SettingsRouter()
    router.openStyle("minimal")
    #expect(router.pane == .styles)
    #expect(router.styleID == "minimal")
}
```

- [ ] **Step 2: Run it and watch it fail.** Run: `./scripts/test.sh --filter pencilOpensTheActiveStyleInTheEditor`. Expected: compile error, no member `openStyle`.
- [ ] **Step 3: Implement `openStyle`.** StylesSettings uses `.onChange(of: router.styleID)` plus `.onAppear` to set its `selection` and push the editor.
- [ ] **Step 4: Add the pencil.**
  - **Floating Dock:** its own circle right of the bar, same height and material, SF Symbol `pencil`, help "Edit Style".
  - **Edge / Taskbar:** a button at the bar's right end.
  - **Auto-hide:** shows and hides with the bar.
  - Tap → `state.openStyleEditor()`. App menu strips start after the pencil.
- [ ] **Step 5: Run the suite.** Run: `./scripts/test.sh`. Expected: all pass. Run `./scripts/snapshot.sh --styles work,focus --sizes 1728x1117` and look at the Dock: the pencil sits right of the bar on Work (floating) and inside the bar on an edge-shaped style.
- [ ] **Step 6: Commit** — "Pencil beside the Dock opens the current style in the editor".

### Task 2: Finer grid (46 pt step) with an exact migration

**Files:**
- Modify: `Sources/CleanSpace/Home/HomeLayout.swift`:
  - `WidgetSize` constants
  - `HomeGridMetrics` (cell 30, even counts)
  - `AxisAnchor.position` (center snaps to even)
  - `fileVersion = 3` and `migrateToFine`
  - `WidgetKind.sizes` uses the constants
- Modify: `Sources/CleanSpace/Styles/Style.swift` (`StylePresets.anchoredLayout` / `layout(for:)`: tables stay in old units and pass through `scaled(by: 2)`; `plan(for:)` sizes come from the constants)
- Modify: `Sources/CleanSpace/Home/Composer.swift` (every cell constant ×2: hero width ≤ 8, `cols >= width*2 + 8`, shelf height 4, block hero height default 4)
- Modify: `Sources/CleanSpace/Home/WallpaperMap.swift` (headline window 8 columns)
- Modify: `Sources/CleanSpace/Widgets/*.swift`, `Sources/CleanSpace/Home/HomeScreenView.swift`:
  - views receive `widget.size.design` where they received `widget.size`
  - the drag in `editOverlay` uses the new stride
  - `GridDots` draws one dot per 2×2 cells
- Modify tests that hard-code cell values: `CompositionTests.swift`, `StyleTests.swift`, `HomeLayoutTests` (whatever file holds grid tests). Double their grids and coordinates; don't weaken assertions.
- Test: `Tests/CleanSpaceTests/StyleTests.swift` (new tests below)

**Interfaces:**
- Produces:
  - `WidgetSize.design: WidgetSize`, which is `WidgetSize(w: max(1, w/2), h: max(1, h/2))`: the old-unit size widget views branch on.
  - `WidgetInstance.scaled(by k: Int) -> WidgetInstance`, which multiplies col, row, size and offsets.
  - `HomeStore.fileVersion == 3`.
- Center anchor: `position = ((count − length) / 4) * 2 + offset` (an even column), so a doubled offset lands exactly where the old one did on every screen.

- [ ] **Step 1: Write the failing tests**

```swift
@Test(arguments: [CGSize(width: 1440, height: 900), CGSize(width: 1728, height: 1117), CGSize(width: 2560, height: 1440)])
func finerGridKeepsEveryWidgetWhereItWas(screen: CGSize) throws {
    // A v2 file: every preset layout as the old build saved it.
    let file = tempURL(); defer { try? FileManager.default.removeItem(at: file) }
    try writeV2HomeFile(to: file)               // helper: StylePresets tables in old units, version 2
    let home = HomeStore(fileURL: file)
    for style in StylePresets.all {
        home.activate(styleID: style.id)
        home.updateScreen(screen)
        let fine = HomeGridMetrics(size: screen, style: style)
        for w in home.widgets {
            // Test-only helpers: `scaledDown` halves a widget back to old units; `legacyFrame` is the stride-92 maths and the old column formula.
            let old = legacyFrame(of: w.scaledDown, screen: screen, style: style)
            #expect(fine.frame(w.rect) == old, "\(style.id) \(w.kind)")
        }
    }
}

@Test func gridCountsAreEvenAndStepIs46() {
    let m = HomeGridMetrics(size: CGSize(width: 1728, height: 1117))
    #expect(m.columns % 2 == 0 && m.rows % 2 == 0)
    #expect(HomeGridMetrics.stride == 46)
    #expect(WidgetSize.small == WidgetSize(w: 4, h: 4) && WidgetSize.small.design == WidgetSize(w: 2, h: 2))
}

@Test func v1FileStillLoads() throws {
    let file = tempURL(); defer { try? FileManager.default.removeItem(at: file) }
    try #"[{"kind":"clock","col":0,"row":0,"size":{"w":2,"h":2}}]"#.write(to: file, atomically: true, encoding: .utf8)
    let home = HomeStore(fileURL: file)
    home.activate(styleID: "work")
    #expect(!home.widgets.isEmpty)
    #expect(home.widgets.allSatisfy { $0.size.w >= 4 && $0.size.h >= 4 })
}
```

- [ ] **Step 2: Run them and watch them fail.** Run: `./scripts/test.sh --filter "finerGrid|gridCountsAreEven|v1FileStillLoads"`. Expected: compile errors (`design`, `scaledDown`/`legacyFrame` helpers, `scaled`), then assertion failures.
- [ ] **Step 3: Implement the constants, the even counts, the center snap, `scaled(by:)`, `design`, and the v3 migration.** Migration order in `init(fileURL:)`: v1 → v2 (existing `migrate`), then v2 → v3 (`scaled(by: 2)` on every saved widget). The `autoComposed` key is kept.
- [ ] **Step 4: Move presets, Composer, WallpaperMap and the views to the new units.**
  - Widget views must look identical: snapshot before (on `main` of this task's BASE) and after, all styles at 1728×1117.
- [ ] **Step 5: Run the whole suite and fix the tests that hard-code cells.** Run: `./scripts/test.sh`. Expected: all pass. Run `./scripts/snapshot.sh --sizes 1728x1117,1440x900`. Expected: pixel-identical home screens to BASE's snapshots, apart from the edit-mode dots.
- [ ] **Step 6: Commit** — "Finer home grid: 46 pt step, layouts migrate without moving".

### Task 3: Stretch from any corner and drag, neighbours make room

**Files:**
- Create: `Sources/CleanSpace/Home/LayoutPush.swift`
- Modify: `Sources/CleanSpace/Home/HomeLayout.swift` (`HomeStore` edit session, Undo)
- Modify: `Sources/CleanSpace/Home/HomeScreenView.swift` (`editOverlay`: four corner handles, whole-widget drag, live preview, spring animation)
- Test: `Tests/CleanSpaceTests/LayoutPushTests.swift`

**Interfaces:**
- Produces:
  - `enum LayoutPush { static func resolve(_ start: [WidgetInstance], moving id: UUID, to target: CellRect, columns: Int, rows: Int) -> [WidgetInstance]? }`. It returns nil when no overlap-free layout exists. The moving widget gets exactly `target`.
  - `HomeStore.beginEdit(_ id: UUID)`, `updateEdit(to target: CellRect) -> Bool` (false = keep the last good layout), `endEdit()`, `undoLastEdit()`. `endEdit` reanchors every widget, marks the style manual (`markManual()`) and saves.
- Algorithm (not determined by the signature):
  - Work from `start` every step.
  - Queue the widgets that overlap a placed rect.
  - For each, try displacements in order:
    1. Along the drag direction (the side of the moving widget's growth or travel), by the overlap depth.
    2. Then the other three directions, by the overlap depth.
    3. Then farther steps, one cell at a time.
  - Keep each candidate only if it fits the grid and doesn't overlap the moving widget or any already-settled widget. A displaced widget joins the placed set, and the widgets it overlaps join the queue.
  - Give up (nil) after `columns × rows` displacements.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func growingRightPushesTheNeighbourRight() {
    // a at 0,0 8×4; b at 8,0 8×4; grid 36×20. Stretch a to 12×4.
    let r = LayoutPush.resolve([a, b], moving: a.id, to: CellRect(col: 0, row: 0, w: 12, h: 4), columns: 36, rows: 20)!
    #expect(r.first { $0.id == b.id }!.rect == CellRect(col: 12, row: 0, w: 8, h: 4))
}
@Test func shrinkingBackRestoresNeighbours() {
    // Resolving from the same snapshot with the original rect returns the snapshot.
    #expect(LayoutPush.resolve([a, b], moving: a.id, to: a.rect, columns: 36, rows: 20)! == [a, b])
}
@Test func pushChainsAndNeverOverlaps() { /* 4 widgets in a row; stretch the first; all pairwise free, all present */ }
@Test func noRoomReturnsNil() {
    // Grid full of 4×4 tiles; stretching one to 8×4 has nowhere to push.
    #expect(LayoutPush.resolve(fullGrid, moving: fullGrid[0].id, to: CellRect(col: 0, row: 0, w: 8, h: 4), columns: 8, rows: 8) == nil)
}
@Test func oddSizeSurvivesAScreenChange() { /* stretch to 5×7 through HomeStore, updateGrid to a smaller grid: no overlap, count unchanged */ }
@Test func stretchAndUndo() { /* beginEdit, updateEdit, endEdit, undoLastEdit → widgets == before */ }
@Test func pushStepIsFast() { /* 36×20 grid, 20 widgets, 200 random steps; release median < 4 ms, debug < 20 ms (#if DEBUG) */ }
```

- [ ] **Step 2: Run them and watch them fail.** Run: `./scripts/test.sh --filter LayoutPushTests`. Expected: compile error, no `LayoutPush`.
- [ ] **Step 3: Implement `LayoutPush.resolve` and the `HomeStore` edit session.** Undo keeps one snapshot, the state before the last `beginEdit`. ⌘Z in edit mode calls `undoLastEdit()`.
- [ ] **Step 4: Add the view.**
  - A round handle (14 pt) at each corner. Dragging one moves that corner; the opposite corner stays fixed. The size is clamped to ≥ 4×4 and snapped to cells.
  - A whole-widget drag uses `updateEdit` with a moved rect.
  - The neighbours animate with `.spring(response: 0.3, dampingFraction: 0.8)`, and a dashed outline shows the snapped target.
  - The old `move` / `resize` calls from the overlay are removed. The Size menu goes through the same session.
- [ ] **Step 5: Run the suite and look at edit mode.** Run: `./scripts/test.sh`. Expected: all pass, including `-c release` for `pushStepIsFast`.
  - Add an edit-mode render to the snapshot tool (`--editing`): the Work home screen in edit mode with handles. Look at it.
- [ ] **Step 6: Commit** — "Widgets stretch from any corner and neighbours make room".

### Task 4: Content grows with the widget

**Files:**
- Modify: `Sources/CleanSpace/Widgets/MailWidget.swift`, `GoogleWidgets.swift`, `GoogleNative.swift` (Tasks, Drive, Keep), `AppleNative.swift` (Reminders), `EventWidgets.swift` (Calendar), `NotesTodoWidgets.swift` / `OwnNative.swift` (To-Do, Note), and the Inbox and Recent panels.
- Modify: the fetchers that cap item counts (Mail via Apple Mail, Tasks, Drive): up to 50.
- Create: `Sources/CleanSpace/Widgets/FillingList.swift`
- Test: `Tests/CleanSpaceTests/WidgetContentTests.swift`

**Interfaces:**
- Produces:
  - `struct FillingList<Item: Identifiable, Row: View>: View`, with `init(_ items: [Item], scrolls: Bool, @ViewBuilder row: @escaping (Item) -> Row)`. It's a vertical scroll view when `scrolls` is true, and plain clipped rows otherwise.
  - `enum WidgetShape { case square, wide, tall; static func of(_ size: WidgetSize) -> WidgetShape }`. Wide when w ≥ 1.8·h, tall when h ≥ 1.8·w.
  - `enum GridFill { static func columns(width: CGFloat, minItem: CGFloat) -> Int }` for Drive, Keep and Reminders.
  - Edit mode reaches the widgets through `@Environment(\.isEditingWidgets)` (new `EnvironmentValues` key), so lists don't scroll while editing.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func shapeFollowsTheProportions() {
    #expect(WidgetShape.of(WidgetSize(w: 12, h: 4)) == .wide)
    #expect(WidgetShape.of(WidgetSize(w: 4, h: 8)) == .tall)
    #expect(WidgetShape.of(WidgetSize(w: 7, h: 6)) == .square)
}
@Test func gridListsAddColumnsWithWidth() {
    #expect(GridFill.columns(width: 168, minItem: 140) == 1)
    #expect(GridFill.columns(width: 536, minItem: 140) == 3)
}
@Test func mailShowsEveryFetchedMessage() { /* MailContent with 30 messages at 8×16 renders 30 rows (count via a testing hook), not prefix(4) */ }
```

- [ ] **Step 2: Run them and watch them fail.** Run: `./scripts/test.sh --filter WidgetContentTests`. Expected: compile errors.
- [ ] **Step 3: Implement `WidgetShape`, `GridFill`, `FillingList` and the environment key.**
- [ ] **Step 4: Move every list widget to the new pieces.**
  - Remove each fixed `prefix(n)` from a list widget's rows.
  - Row lists stay one column; grid lists use `GridFill`.
  - The non-list widgets pick their layout with `WidgetShape` from the real size and fill it with the `Typo` scale.
- [ ] **Step 5: Run the suite and the snapshots.** Run: `./scripts/test.sh`. Expected: all pass. Run `./scripts/snapshot.sh --styles work --sizes 1728x1117` with Gmail and Tasks at 8×4, 8×12, 16×8, and a clock at 12×4, 4×8 and 8×8. Add these as a `--widget-sizes` sheet in the snapshot tool.
- [ ] **Step 6: Commit** — "List widgets fill their size and scroll; other widgets pick a layout by shape".

### Task 5: Arrange keeps chosen sizes; a clear way into editing

**Files:**
- Modify: `Sources/CleanSpace/Home/HomeLayout.swift`:
  - `WidgetInstance.sizeLocked: Bool`, Codable and optional (default false)
  - set by `endEdit` when the size changed, and by the Size menu
  - cleared by `resetToPreset`
- Modify: `Sources/CleanSpace/Home/SmartLayout.swift` (`plan(from:)`: a locked widget gets `sizes == [size]`)
- Modify: `Sources/CleanSpace/Home/Composer.swift` (`sizes(for:)` returns only `[size]` for a locked item; `PlannedWidget` carries `locked: Bool`)
- Modify: `Sources/CleanSpace/Home/HomeScreenView.swift`:
  - "Edit Widgets" first in both context menus, with SF Symbol `arrow.up.left.and.arrow.down.right`; it becomes "Done Editing" in edit mode
  - a long press (0.5 s) on a widget enters edit mode
  - a prominent Done button top-centre in edit mode
- Test: `Tests/CleanSpaceTests/StyleTests.swift`, `CompositionTests.swift`

**Interfaces:**
- Consumes: `HomeStore.beginEdit/updateEdit/endEdit` (Task 3); `WidgetSize` constants (Task 2).
- Produces: `WidgetInstance.sizeLocked`, `PlannedWidget.locked`.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func arrangeKeepsAStretchedSize() {
    // photoHome; stretch the first widget to 10×6 via the edit session; arrangeAroundWallpaper();
    // that widget's size is still 10×6, and every widget is still there.
}
@Test func compositionKeepsALockedHugeWidget() {
    // CompositionTests: forest map 36×20, plan with one locked 13×9 item:
    // result (shape or fallback) contains it at 13×9, or compose leaves the layout unchanged.
}
@Test func smallerDisplayKeepsLockedWidgets() {
    // lock two 16×10 widgets, updateGrid to 20×12: same ids, no overlaps.
}
@Test func resetClearsLocks() { /* lock, resetToPreset → no widget sizeLocked */ }
@Test func sizeMenuLocks() { /* choose .large through the Size path → sizeLocked */ }
```

- [ ] **Step 2: Run them and watch them fail.** Run: `./scripts/test.sh --filter "arrangeKeeps|compositionKeepsALocked|smallerDisplayKeeps|resetClearsLocks|sizeMenuLocks"`. Expected: compile errors (no `sizeLocked`).
- [ ] **Step 3: Implement the flag through SmartLayout, Composer and the reset paths.**
- [ ] **Step 4: Add the menu entries, the long press and the Done button.** Esc still exits.
- [ ] **Step 5: Run the suite and the snapshots.** Run: `./scripts/test.sh`. Expected: all pass. Run `./scripts/snapshot.sh --layout --styles work,minimal --sizes 1728x1117`. Expected: no ⚠️ beyond the two already accepted (Dan Freeman, Andreas Gucklhorn).
- [ ] **Step 6: Commit** — "Arrange keeps sizes you chose; Edit Widgets first in the menu, long press and a Done button". Update `docs/ROADMAP.md`: task 8 becomes this work, and Style import/export moves to Phase 6.
