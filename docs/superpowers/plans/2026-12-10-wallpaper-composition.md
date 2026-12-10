# Wallpaper Composition Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Lay the home screen out around any library photo. Widgets sit as one designed shape (wings, column, shelf or corner block) on the photo's dark masses, and the light and the subject stay open.

**Architecture:**
- The photo analysis gains per-cell brightness, mass and light, plus a horizon.
- `WallpaperMap` maps those onto the home grid through the same crop `BusyMap` uses.
- A new `Composer` builds each shape in both mirrors, scores it against the map and places the plan in the winner. It falls back to `SmartLayout` when no shape qualifies.
- `HomeStore` remembers which layouts the engine made, and recomposes them on a wallpaper or screen change.

**Tech Stack:** Swift 5.10+, SwiftUI, Vision (already used), Swift Testing (`scripts/test.sh`).

**Spec:** `docs/superpowers/specs/2026-12-10-wallpaper-composition-design.md`

## Global Constraints

- Only photo wallpapers (`style.customWallpaperPath` with an analysis) are composed. Gradients and the 5 built-in scenes keep today's layouts.
- At most 6–8 widgets. Widgets inside a shape touch at the grid gap (`HomeGridMetrics.gap` = 16): a column has one width, a shelf one height.
- Never cover a subject. Never put a widget cell on strong light.
- A widget the user added is never deleted. Only `optional` items from a style's preset plan may drop.
- Choosing a shape takes under 10 ms per photo.
- The headline's height and `gridTop` stay as they are. Only its horizontal centre moves.
- Snapshot review conditions: 1728×1117, Work's plan (6 widgets) and Minimal's plan with the Weekday headline, over the 27 deduplicated library photos.

## Review Focus

1. **Photo not analysed yet** (just imported): the layout stays untouched, and composes once the analysis lands. Test in Task 5.
2. **Gradient or built-in wallpaper chosen:** no composition, and the layout is unchanged. Test in Task 5.
3. **Small grid (12×6) with 8 user widgets:** no overlaps, nothing deleted, and leftovers are placed by the fallback. Test in Task 3.
4. **An `analysis.json` stored by version 2:** still decodes, and is redone because of the version bump. Test in Task 1.
5. **Manual edit, then the screen size changes:** the layout is only re-anchored, not recomposed. Test in Task 5.

---

### Task 1: Mass, light, brightness and horizon in the photo analysis

**Files:**
- Modify: `Sources/CleanSpace/Styles/PhotoAnalysis.swift`
- Test: `Tests/CleanSpaceTests/PhotoLibraryTests.swift`

**Interfaces:**
- Produces, on `PhotoAnalysis` (all new fields optional so v2 files decode):
  - `var brightness: [Double]?`: 16×10 cells, row by row from the top-left, each the mean luminance 0…1.
  - `var mass: [Double]?`: 0…1, dark relative to the photo's median, supported by dark neighbours, 0 inside subjects.
  - `var light: [Double]?`: 0…1, cells much brighter than the median, plus a 1-cell halo around a bright subject.
  - `var horizon: Double?`: 0…1 from the top, or nil when no row-to-row brightness step spans most of the width.
  - `func mass(column: Int, row: Int) -> Double` and `func light(column: Int, row: Int) -> Double`: 0 when the arrays are nil.
- `PhotoAnalysis.currentVersion = 3`.

- [ ] **Step 1: Write the failing tests** in `PhotoLibraryTests`, using a new synthetic `static func forest() throws -> CGImage`. It is 1600×1000: columns 0–3 and 12–15 dark (#101810), a bright warm path in columns 6–9 (#F0D8A0), the rest mid (#506040).

```swift
@Test func findsMassesAndLight() throws {
    let a = try #require(PhotoAnalyzer.analyze(try Self.forest()))
    #expect(a.version == 3)
    #expect(a.mass(column: 1, row: 5) > 0.6 && a.mass(column: 14, row: 5) > 0.6)
    #expect(a.light(column: 7, row: 5) > 0.6)
    #expect(a.mass(column: 7, row: 5) < 0.2 && a.light(column: 1, row: 5) < 0.2)
    #expect(a.brightness?.count == PhotoAnalysis.columns * PhotoAnalysis.rows)
}

@Test func findsTheHorizon() throws {
    // Top 55% bright sky (#C8B0A0), bottom 45% dark land (#181818).
    let a = try #require(PhotoAnalyzer.analyze(try Self.twoBands(split: 0.55)))
    #expect(abs((a.horizon ?? -1) - 0.55) < 0.08)
    #expect(a.mass(column: 8, row: 8) > 0.6)
}

@Test func version2AnalysisStillDecodes() throws {
    let v2 = #"{"version":2,"luminance":0.3,"topLuminance":0.2,"palette":["#000000"],"colorfulness":0.1,"warmth":0,"interest":[],"subjects":[],"mood":["dark"]}"#
    let a = try JSONDecoder().decode(PhotoAnalysis.self, from: Data(v2.utf8))
    #expect(a.version < PhotoAnalysis.currentVersion && a.mass == nil && a.mass(column: 0, row: 0) == 0)
}
```

- [ ] **Step 2: Run** `./scripts/test.sh --filter PhotoAnalysisTests`. Expected: FAIL (`forest`, `mass(column:row:)` not defined).
- [ ] **Step 3: Implement** in `PhotoAnalyzer.analyze(_ image: CGImage)`, reusing the `lum` buffer.
  - Average `lum` into a 16×10 `brightness` grid, the same way `detailGrid` buckets.
  - `mass` = clamp((median − b) / median · k) for each cell, smoothed with its 4-neighbours, and 0 where a `subjects` rect covers the cell.
  - `light` = clamp((b − median) / (1 − median) · k), plus a halo of 1 cell around subjects whose mean brightness is over the median.
  - `horizon` = the row boundary with the largest mean |Δbrightness| that holds in ≥ 70% of the columns, or nil.
  - The constants `k` are the builder's to tune (Task 6 calibrates them against the 27 photos).
- [ ] **Step 4: Run** `./scripts/test.sh`. Expected: all pass.
- [ ] **Step 5: Commit:** `git commit -m "Photo analysis: dark masses, light, per-cell brightness and the horizon (analysis v3)"`

### Task 2: WallpaperMap, the photo's masses and light on the home grid

**Files:**
- Create: `Sources/CleanSpace/Home/WallpaperMap.swift`
- Modify: `Sources/CleanSpace/Home/SmartLayout.swift`: move the crop maths out of `BusyMap.from` into `PhotoCrop`, which both use.
- Modify: `Sources/CleanSpace/Home/HomeLayout.swift`: add `func wallpaperMap(for style: Style) -> WallpaperMap?` beside `busyMap(for:)`.
- Test: `Tests/CleanSpaceTests/CompositionTests.swift` (new)

**Interfaces:**
- Consumes: `PhotoAnalysis.mass(column:row:)` and `light(column:row:)`, plus `subjects` and `aspect`, from Task 1.
- Produces:
  - `struct PhotoCrop { init(photoAspect: Double, screen: CGSize); func photoRect(for screenRect: CGRect) -> CGRect }`. The photo rect is in 0…1 photo coordinates, top-left origin.
  - `struct WallpaperMap: Equatable`:
    - stored: `columns: Int`, `rows: Int`, `mass: [Double]`, `light: [Double]`, `subject: [Bool]`, `topBrightness: [Double]` (one value per grid column, for the strip above the grid).
    - functions: `mass(_ r: CellRect) -> Double` (the mean), `maxLight(_ r: CellRect) -> Double`, `touchesSubject(_ r: CellRect) -> Bool`.
    - `static func from(_ a: PhotoAnalysis, screen: CGSize, metrics: HomeGridMetrics) -> WallpaperMap`
    - `static func synthetic(columns: Int, rows: Int, mass: (Int, Int) -> Double, light: (Int, Int) -> Double, subject: (Int, Int) -> Bool = { _, _ in false }) -> WallpaperMap`, for tests.
  - `HomeStore.wallpaperMap(for:)` returns nil for gradients, built-in scenes, and photos not analysed yet.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func mapFollowsTheCropAndCellsSampleTheirPartOfThePhoto() {
    // Analysis with mass only in photo columns 0–3; photo wider than the screen, so its sides are cut.
    let a = TestPhotos.analysis(mass: { c, _ in c <= 3 ? 1 : 0 }, light: { _, _ in 0 }, aspect: 2.0)
    let metrics = HomeGridMetrics(size: CGSize(width: 1600, height: 1000))
    let map = WallpaperMap.from(a, screen: CGSize(width: 1600, height: 1000), metrics: metrics)
    #expect(map.columns == metrics.columns && map.rows == metrics.rows)
    // A 2:1 photo on 1.6:1 loses 10% on each side, so photo column 3 lands near grid column 1.
    #expect(map.mass(CellRect(col: 0, row: 2, w: 1, h: 1)) > 0.5)
    #expect(map.mass(CellRect(col: map.columns / 2, row: 2, w: 1, h: 1)) < 0.1)
}
```

  The existing `SmartLayoutTests.croppedPartOfThePhotoDoesNotCount` guards the `BusyMap` refactor.

  `TestPhotos.analysis(mass:light:subjects:aspect:)` is a test helper that builds a `PhotoAnalysis` v3 with those grids.

- [ ] **Step 2: Run** `./scripts/test.sh --filter CompositionTests`. Expected: FAIL (`WallpaperMap` not defined).
- [ ] **Step 3: Implement** `PhotoCrop`, `WallpaperMap.from` and `HomeStore.wallpaperMap(for:)`.
  - Each cell samples its photo rect, including half a gap, exactly as `BusyMap.from` does today.
  - `subject` uses the same `< 0.25` area filter as `BusyMap`.
- [ ] **Step 4: Run** `./scripts/test.sh`. Expected: all pass, including every `SmartLayoutTests` test.
- [ ] **Step 5: Commit:** `git commit -m "WallpaperMap: masses, light and subject of the photo on the home grid"`

### Task 3: Composer, shapes scored against the map

**Files:**
- Create: `Sources/CleanSpace/Home/Composer.swift`
- Modify: `Sources/CleanSpace/Home/SmartLayout.swift`: `arrange(_:busy:)` gains `around placed: [WidgetInstance] = []`, so it can fill in leftovers next to a composition.
- Test: `Tests/CleanSpaceTests/CompositionTests.swift`

**Interfaces:**
- Consumes: `WallpaperMap` (Task 2); `PlannedWidget`, `WidgetImportance` and `SmartLayout.arrange` (existing).
- Produces:
  - `enum CompositionShape: String, CaseIterable { case wings, column, cornerBlock, shelf }`. The case order is the tie-break order.
  - `struct Composition { var shape: CompositionShape; var mirrored: Bool; var widgets: [WidgetInstance]; var score: Double }`
  - `enum Composer`:
    - `static func compose(_ plan: [PlannedWidget], map: WallpaperMap, busy: BusyMap) -> Composition?`. It returns nil when no shape qualifies.
    - `static let lightLimit: Double`: no widget cell may exceed it. The builder tunes it in Task 6, starting at 0.6.

Shape rules (the spec's §3–§5, made exact):
- **column:**
  - One stack against the left or right edge. Its width is the widest size the hero supports ≤ 4 columns.
  - Every widget takes its supported size with that width, otherwise the widest smaller one, aligned to the outer edge.
  - It is stacked from the top row down with no empty cells. It may start lower to sit on mass.
- **wings:**
  - Two columns as above, one per edge, both starting at the same row.
  - The hero goes in the wing with more mass. The rest are assigned greedily to whichever wing is shorter.
- **cornerBlock:**
  - The hero sits in a corner.
  - The rest pack beside it into the smallest bounding rectangle, with no more than 1 empty cell inside it.
- **shelf:**
  - One row of widgets, all at height 2, side by side and centred on the widest stretch of mass.
  - Its top row is the first grid row below the map's horizon, or the row with the most mass.
- **Placing each shape:** every shape is tried in both mirrors and at every start row or column that fits. Placements where any cell `touchesSubject`, or where `maxLight > lightLimit`, are discarded.
- **Score** (higher is better): the cell-weighted mean `mass` of the widget cells, minus 0.5 × the |left/right mass imbalance| between the shape's side and the photo's side.
- **Choosing:** the best placement per shape wins, then the best shape. Ties within 0.02 go by `CompositionShape` order.
- **Leftovers:**
  - Items that don't fit the shape are passed to `SmartLayout.arrange(rest, busy: busy, around: shaped)`.
  - `optional` items may still drop there, exactly as today. Others are always placed.

- [ ] **Step 1: Write the failing tests** (synthetic maps on a 18×8 grid unless noted)

```swift
@Test func forestGetsWings() throws {
    let map = WallpaperMap.synthetic(columns: 18, rows: 8, mass: { c, _ in c < 4 || c >= 14 ? 0.9 : 0.1 },
                                     light: { c, _ in (7...10).contains(c) ? 0.9 : 0 })
    let result = try #require(Composer.compose(Self.workPlan, map: map, busy: .empty(columns: 18, rows: 8)))
    #expect(result.shape == .wings)
    #expect(result.widgets.allSatisfy { map.maxLight($0.rect) <= Composer.lightLimit })
}

@Test func mountainOnOneSideGetsAColumnOnThatSide() throws {
    let map = WallpaperMap.synthetic(columns: 18, rows: 8, mass: { c, _ in c >= 12 ? 0.9 : 0.05 }, light: { _, _ in 0.1 })
    let result = try #require(Composer.compose(Self.workPlan, map: map, busy: .empty(columns: 18, rows: 8)))
    #expect(result.shape == .column && result.widgets.allSatisfy { $0.col >= 12 })
}

@Test func darkLandUnderAGlowingHorizonGetsAShelf() throws { /* rows 0–3 light 0.8 at row 3, rows 5–7 mass 0.9 → .shelf, all widgets row >= 5 */ }

@Test func neverCoversTheMoon() throws { /* subject at cols 8–9 rows 2–3, light halo; mass everywhere else 0.6 → no widget touchesSubject */ }

@Test func similarPhotosGetTheSameShape() throws { /* forest map and the same map with mass ±0.03 noise → same shape */ }

@Test func allBrightHasNoComposition() {
    let map = WallpaperMap.synthetic(columns: 18, rows: 8, mass: { _, _ in 0 }, light: { _, _ in 0.9 })
    #expect(Composer.compose(Self.workPlan, map: map, busy: .empty(columns: 18, rows: 8)) == nil)
}

@Test func userWidgetsAreNeverDroppedOnASmallGrid() throws {
    // 12×6 grid, mass only in the left 3 columns, 8 user widgets (plan(from:) → hero + secondary).
    let result = try #require(Composer.compose(SmartLayout.plan(from: Self.eightWidgets), map: Self.leftMass(12, 6), busy: .empty(columns: 12, rows: 6)))
    #expect(result.widgets.count == 8)
    for (i, a) in result.widgets.enumerated() { for b in result.widgets[(i + 1)...] { #expect(!a.rect.intersects(b.rect)) } }
}

@Test func choosingIsFast() {
    let clock = ContinuousClock()
    let t = clock.measure { for _ in 0..<20 { _ = Composer.compose(Self.workPlan, map: Self.forestMap, busy: .empty(columns: 18, rows: 8)) } }
    #expect(t / 20 < .milliseconds(10))
}
```

  `workPlan = StylePresets.plan(for: "work")!`.

- [ ] **Step 2: Run** `./scripts/test.sh --filter CompositionTests`. Expected: FAIL (`Composer` not defined).
- [ ] **Step 3: Implement** `Composer.compose` and the `around:` parameter, following the shape rules above.
- [ ] **Step 4: Run** `./scripts/test.sh`. Expected: all pass.
- [ ] **Step 5: Commit:** `git commit -m "Composer: widgets in wings, a column, a corner block or a shelf on the photo's masses"`

### Task 4: Headline centred over the open light

**Files:**
- Modify: `Sources/CleanSpace/Home/WallpaperMap.swift`: add `headlineCenter`.
- Modify: `Sources/CleanSpace/Home/HomeLayout.swift`: `HomeStore.headlineCenter(for style: Style) -> CGFloat?`
- Modify: `Sources/CleanSpace/Home/HomeScreenView.swift:40-47`: the `HeadlineView` frame is centred at that x instead of across the full width.
- Test: `Tests/CleanSpaceTests/CompositionTests.swift`

**Interfaces:**
- Consumes: `WallpaperMap.topBrightness` (Task 2) and the composed `widgets` (Task 3).
- Produces: `func headlineCenter(avoiding widgets: [CellRect]) -> Double?`. It is the 0…1 screen x of the brightest stretch of `topBrightness` that is at least 4 columns wide and not above a widget's columns. It returns nil when the strip's brightness varies by less than 0.1, and the view then centres as today.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func headlineSitsOverTheLightPath() throws {
    let map = Self.forestMap   // topBrightness peaks at columns 7–10 of 18
    let center = try #require(map.headlineCenter(avoiding: [CellRect(col: 0, row: 0, w: 4, h: 8), CellRect(col: 14, row: 0, w: 4, h: 8)]))
    #expect(abs(center - 0.5) < 0.08)
}
@Test func evenSkyKeepsTheHeadlineCentred() { /* flat topBrightness → nil */ }
```

- [ ] **Step 2: Run** `./scripts/test.sh --filter CompositionTests`. Expected: FAIL.
- [ ] **Step 3: Implement** `headlineCenter`, `HomeStore.headlineCenter(for:)`, and the view change. The x is converted to points with the screen width. The headline is clamped so it stays ≥ 40 pt from both edges.
- [ ] **Step 4: Run** `./scripts/test.sh`. Expected: all pass.
- [ ] **Step 5: Commit:** `git commit -m "Headline centred over the open, bright part of the photo"`

### Task 5: Compose automatically: wallpaper change, analysis arriving, screen change

**Files:**
- Modify: `Sources/CleanSpace/Home/HomeLayout.swift`
- Modify: `Sources/CleanSpace/App/CleanSpaceApp.swift`: observe wallpaper changes, next to `styleEdits` (line ~210).
- Modify: `Sources/CleanSpace/Styles/ColorEngine.swift`: `PhotoAnalysisIndex` posts `PhotoAnalysisIndex.didChange` after `replace`.
- Test: `Tests/CleanSpaceTests/StyleTests.swift` (in `StyleStoreTests`)

**Interfaces:**
- Consumes: `Composer.compose` (Task 3), `HomeStore.wallpaperMap(for:)` (Task 2).
- Produces, on `HomeStore`:
  - `private(set) var autoComposed: Set<String>`: saved in `HomeFile` as `autoComposed: [String]?`. `fileVersion` stays 2, since the field is optional.
  - `@discardableResult func compose(styleID: String) -> Bool`:
    - It lays out that style's current widgets with `SmartLayout.plan(from:)`. It writes `layouts[styleID]` (and `widgets` if active) and inserts the id into `autoComposed`.
    - It returns false and changes nothing when the map is nil. In that case it records the id in `pendingCompose`.
  - `func analysisArrived()`: composes every id in `pendingCompose` whose map now exists.
  - `arrangeAroundWallpaper()` calls `compose(styleID: activeStyleID)`.
  - `arrangeStylePlan()` uses the preset plan with `Composer`. Both fall back to `SmartLayout` when `compose` returns nil.
  - `add`, `remove`, `move` and `resize` remove `activeStyleID` from `autoComposed`.
  - `updateGrid`: when the grid changes, an `autoComposed` active style is composed again. Otherwise it re-anchors as today.
- AppState keeps a `[styleID: String?]` of the last seen `customWallpaperPath`. On a `styles` change it calls `home.compose(styleID:)` for each style whose path changed to a non-nil one.

- [ ] **Step 1: Write the failing tests**

```swift
@Test func choosingAPhotoComposesThatStyle() { /* HomeStore with an injected wallpaperMap provider returning forestMap → compose("work") true, autoComposed contains "work", layout differs from preset */ }
@Test func unanalysedPhotoWaitsThenComposes() { /* provider nil → compose false, layout unchanged; provider set, analysisArrived() → composed */ }
@Test func gradientWallpaperLeavesTheLayoutAlone() { /* map nil and no photo path → layout identical before/after */ }
@Test func manualEditStopsRecomposeOnScreenChange() { /* compose, move a widget, updateScreen to a new size → widget kept its anchor (no compose) */ }
@Test func composedLayoutRecomposesOnScreenChange() { /* compose, updateScreen new size → still autoComposed, layout recomputed */ }
```

  To make these testable, `HomeStore` gets `var mapProvider: (Style) -> WallpaperMap?`, which defaults to `wallpaperMap(for:)`.

- [ ] **Step 2: Run** `./scripts/test.sh --filter StyleStoreTests`. Expected: FAIL.
- [ ] **Step 3: Implement** the `HomeStore` changes, the AppState observer, and the `PhotoAnalysisIndex.didChange` notification. `analysisArrived` is called on the main actor.
- [ ] **Step 4: Run** `./scripts/test.sh`. Expected: all pass.
- [ ] **Step 5: Commit:** `git commit -m "Home screen composes itself when a photo is chosen, its analysis arrives or the screen changes"`

### Task 6: Snapshot review over the 27 photos, and calibration

**Files:**
- Modify: `Sources/CleanSpace/Tools/SnapshotTool.swift:628-660`: the `--layout` sheet.
- Modify: constants in `PhotoAnalysis.swift` and `Composer.swift`, as calibration needs.

**Interfaces:**
- Consumes: everything above.
- Produces:
  - `build/snapshots/layout-work.png` and `layout-minimal.png`. Each tile is labelled `photographer · shape (mirrored?) · N widgets`, plus `⚠️ light` or `⚠️ subject` when a widget breaks a rule.
  - The overlay tints `light` cells yellow and `mass` cells blue, replacing `BusyOverlay`'s red busy tint.

- [ ] **Step 1: Implement** the label and overlay. The loop uses `home.compose(styleID:)` in place of `arrangeStylePlan()`.
- [ ] **Step 2: Run** `./scripts/snapshot.sh --layout --styles work,minimal --sizes 1728x1117`. Expected: 27 tiles each, and a stdout line per photo.
- [ ] **Step 3: Review the sheets yourself** against the spec's rule (widgets on masses; light and subject open). Tune the `k` constants and `lightLimit` until no tile shows ⚠️, and the moon, forest and lake photos land as C and A did in the mockups. Re-run Step 2 after each change.
- [ ] **Step 4: Run** `./scripts/test.sh`. Expected: all pass, with calibration not breaking the synthetic cases.
- [ ] **Step 5: Commit:** `git commit -m "Layout review sheet shows the chosen shape, mass and light; analysis and composer tuned on the library"`
- [ ] **Step 6: Send** both sheets to the user for approval. This is phase 4's "done when" check.
