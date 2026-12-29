import XCTest

final class LivePreviewTests: XCTestCase {
    private var directory: URL!
    private var file: URL { directory.appendingPathComponent("items.json") }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func load(_ text: String) throws -> PresetDocument {
        try Data(text.utf8).write(to: file)
        let document = PresetDocument(fileURL: file)
        document.load()
        XCTAssertNil(document.loadError)
        return document
    }

    func testLivePathTrackingAcrossMoveEditDuplicateAndForeignFile() throws {
        let document = try load("""
        [{"type":"timeButton"},{"type":"timeButton"},{"type":"battery"}]
        """)
        let ids = document.items.map(\.id)
        let original = try XCTUnwrap(document.savedRevision)

        // Identical items moved across one another wait for reload.
        document.move(in: .center, from: IndexSet(integer: 0), to: 2)
        XCTAssertNil(document.livePath(for: ids[0], revision: original))
        XCTAssertNil(document.livePath(for: ids[1], revision: original))
        XCTAssertEqual(document.livePath(for: ids[2], revision: original), [2])

        try document.save()
        XCTAssertNil(document.livePath(for: ids[0], revision: nil)) // pending controller reload
        let applied = PresetRevision(url: file, data: try Data(contentsOf: file))
        XCTAssertEqual(document.livePath(for: ids[0], revision: applied), [1])
        XCTAssertEqual(document.livePath(for: ids[1], revision: applied), [0])
        XCTAssertFalse(document.isDirty)

        // Add, duplicate, delete, edit, and foreign file revision checks.
        let doc2 = try load("""
        [{"type":"staticButton","title":"A"},{"type":"staticButton","title":"B"},{"type":"battery"}]
        """)
        let rev2 = doc2.savedRevision
        let ids2 = doc2.items.map(\.id)
        let copy = try XCTUnwrap(doc2.duplicate(id: ids2[0]))
        XCTAssertNil(doc2.livePath(for: copy, revision: rev2))
        XCTAssertNil(doc2.livePath(for: ids2[1], revision: rev2))
        XCTAssertEqual(doc2.livePath(for: ids2[0], revision: rev2), [0])
        doc2.remove(id: ids2[0])
        XCTAssertNil(doc2.livePath(for: copy, revision: rev2))
        XCTAssertEqual(doc2.livePath(for: ids2[1], revision: rev2), [1])
        let added = doc2.add(type: "timeButton", align: .right)
        XCTAssertNil(doc2.livePath(for: added, revision: rev2))
        var changed = try XCTUnwrap(doc2.item(withID: ids2[1]))
        changed.json["title"] = .string("C")
        doc2.update(changed)
        XCTAssertNil(doc2.livePath(for: ids2[1], revision: rev2))
        let foreign = PresetRevision(url: directory.appendingPathComponent("other.json"), data: try Data(contentsOf: file))
        XCTAssertNil(doc2.livePath(for: ids2[2], revision: foreign))
    }

    func testNestedGroupBindingsAndAdvancedEdits() throws {
        let document = try load("""
        [{"type":"group","items":[{"type":"group","items":[{"type":"timeButton"},{"type":"battery"}]}],"title":"Info","extra":7}]
        """)
        let outer = document.items[0]
        let inner = try XCTUnwrap(outer.children?.first)
        let clock = try XCTUnwrap(inner.children?.first)
        XCTAssertEqual(document.ancestors(of: clock.id), [outer.id, inner.id])
        XCTAssertEqual(document.livePath(for: clock.id, revision: document.savedRevision), [0, 0, 0])

        let revision = document.savedRevision
        document.moveChildren(ofGroup: inner.id, from: IndexSet(integer: 0), to: 2)
        XCTAssertNil(document.livePath(for: clock.id, revision: revision))
        XCTAssertNil(document.livePath(for: outer.id, revision: revision))
        XCTAssertEqual(document.livePath(for: inner.id, revision: revision, checkingChildren: false), [0, 0])

        var attributes = outer.json
        attributes["title"] = .string("Stats")
        try document.applyJSON(attributes, to: outer.id)
        XCTAssertEqual(document.item(at: [0, 0, 1])?.id, clock.id)
        try document.save()
        let text = try String(contentsOf: file)
        XCTAssertFalse(text.contains(clock.id.uuidString))
        XCTAssertTrue(text.contains("\"extra\": 7"))
        document.revert()
        XCTAssertEqual(document.item(at: [0, 0, 1])?.type, "timeButton")
        XCTAssertNil(document.livePath(for: clock.id, revision: document.savedRevision))
    }

    func testPreviewClickResolution() {
        XCTAssertEqual(PreviewClick.resolve(count: 1, option: false, group: true), .select)
        XCTAssertEqual(PreviewClick.resolve(count: 1, option: false, group: false), .select)
        XCTAssertEqual(PreviewClick.resolve(count: 2, option: false, group: true), .enterGroup)
        XCTAssertEqual(PreviewClick.resolve(count: 2, option: false, group: false), .ignore)
        XCTAssertEqual(PreviewClick.resolve(count: 1, option: true, group: false), .test)
        XCTAssertEqual(PreviewClick.resolve(count: 2, option: true, group: true), .ignore)
    }

    func testTouchBarGeometryAndMountedBounds() {
        // Classic 1085pt bar (virtual Escape)
        let classic = TouchBarGeometry(panelWidth: nil, mounted: nil, mode: .current)
        XCTAssertFalse(classic.hasPhysicalEscape)
        XCTAssertEqual(classic.panelOriginX, 0)
        XCTAssertEqual(classic.width, 1085)
        XCTAssertEqual(classic.deckWidth, 1085)
        XCTAssertEqual(classic.oledFrame, CGRect(x: 0, y: 0, width: 1085, height: 30))
        XCTAssertEqual(classic.application, CGRect(x: 80, y: 0, width: 685, height: 30))
        XCTAssertEqual(classic.controlStrip.width, 304)
        XCTAssertEqual(classic.touchIDFrame, .zero)

        // Modern 1004pt bar (physical Escape + Touch ID)
        let modern = TouchBarGeometry(panelWidth: 1004, mounted: nil, mode: .collapsed)
        XCTAssertTrue(modern.hasPhysicalEscape)
        XCTAssertEqual(modern.panelOriginX, 80)
        XCTAssertEqual(modern.oledFrame, CGRect(x: 80, y: 0, width: 1004, height: 30))
        XCTAssertEqual(modern.escape, CGRect(x: 0, y: 0, width: 64, height: 30))
        XCTAssertEqual(modern.application.width, 684)
        XCTAssertEqual(modern.application.minX, 80)
        XCTAssertEqual(modern.touchIDFrame, CGRect(x: 1100, y: 0, width: 48, height: 30))
        XCTAssertEqual(modern.deckWidth, 1148)

        let expanded = TouchBarGeometry(panelWidth: 1004, mounted: nil, mode: .expanded)
        XCTAssertTrue(expanded.application.isEmpty)
        XCTAssertEqual(expanded.controlStrip.width, 1004)

        // Mounted AppKit bounds precedence & remembered collapsed bounds
        let compact = CGRect(x: 64, y: 0, width: 836, height: 30)
        for mode in [PreviewControlStrip.current, .collapsed] {
            let bar = TouchBarGeometry(panelWidth: 1004, mounted: compact, mode: mode)
            XCTAssertTrue(bar.usesMountedWidth)
            XCTAssertEqual(bar.application.width, compact.width)
            XCTAssertEqual(bar.application.minX, 80 + compact.minX)
        }
        let full = CGRect(x: 0, y: 0, width: 1004, height: 30)
        XCTAssertEqual(TouchBarGeometry(panelWidth: 1004, mounted: full, mode: .current).application.width, 1004)
        XCTAssertEqual(TouchBarGeometry(panelWidth: 1004, mounted: full, mode: .collapsed).application.width, 684)
        let remembered = TouchBarGeometry(panelWidth: 1004, mounted: full, mode: .collapsed, lastCollapsed: compact)
        XCTAssertEqual(remembered.application.width, 836)
        XCTAssertTrue(remembered.usesMeasuredWidth)
        XCTAssertFalse(remembered.usesMountedWidth)
        XCTAssertEqual(TouchBarGeometry(panelWidth: 1004, mounted: compact, mode: .expanded).application.width, 0)

        // Full-width virtual Escape panel uses no external key slots.
        let fullVirtual = CGRect(x: 0, y: 0, width: 1085, height: 30)
        let fullBar = TouchBarGeometry(panelWidth: 1085, mounted: fullVirtual, mode: .current)
        XCTAssertEqual(fullBar.application, fullVirtual)
        XCTAssertTrue(fullBar.escape.isEmpty && fullBar.controlStrip.isEmpty && fullBar.touchIDFrame.isEmpty)
        XCTAssertEqual(fullBar.deckWidth, 1085)
    }

    func testZoneWidthsZoomSpaceUsageAndMatchAppId() throws {
        // Zone width packing and overflow boundary
        let fit = PreviewZoneWidths(available: 685, left: 450, center: 50, right: 169)
        XCTAssertEqual(fit.left, 450)
        let over = PreviewZoneWidths(available: 685, left: 450, center: 50, right: 170)
        XCTAssertEqual(over.left, 449)
        XCTAssertEqual(over.right, 170)
        XCTAssertEqual(PreviewZoneWidths(available: 685, left: 32, center: 24, right: 40).center, 24)
        let crowded = PreviewZoneWidths(available: 685, left: 2400, center: 1200, right: 1100)
        XCTAssertGreaterThan(crowded.left, 0)
        XCTAssertGreaterThan(crowded.center, 0)
        XCTAssertEqual(crowded.left + crowded.center + crowded.right + crowded.firstGap + crowded.lastGap, 685)

        // Zoom fit clamping
        XCTAssertEqual(PreviewZoom.fit.scale(fitting: 1400, barWidth: 1085), TouchBarMetrics.previewBaseScale, accuracy: 0.0001)
        XCTAssertEqual(PreviewZoom.fit.scale(fitting: 542.5, barWidth: 1085), 0.5, accuracy: 0.0001)

        // Space usage thresholds
        XCTAssertEqual(PreviewSpaceUsage.contentWidth(left: 100, center: 200, right: 150), 466)
        XCTAssertEqual(PreviewSpaceUsage.contentWidth(left: 100, center: 0, right: 150), 258)
        XCTAssertEqual(PreviewSpaceUsage.contentWidth(left: 0, center: 200, right: 0), 200)
        XCTAssertEqual(PreviewSpaceUsage(usedWidth: 400, availableWidth: 685, measured: true, isOverflowing: false, isExpandedControlStrip: false).level, .normal)
        XCTAssertEqual(PreviewSpaceUsage(usedWidth: 620, availableWidth: 685, measured: true, isOverflowing: false, isExpandedControlStrip: false).level, .tight)
        let overflow = PreviewSpaceUsage(usedWidth: 720, availableWidth: 685, measured: true, isOverflowing: true, isExpandedControlStrip: false)
        XCTAssertEqual(overflow.level, .overflow)
        XCTAssertEqual(overflow.fillRatio, 1.0)
        let expanded = PreviewSpaceUsage(usedWidth: 400, availableWidth: 0, measured: false, isOverflowing: false, isExpandedControlStrip: true)
        XCTAssertEqual(expanded.level, .overflow)
        XCTAssertEqual(expanded.fillRatio, 1.0)

        let doc = try load("""
        [{"type":"staticButton","title":"Safari","matchAppId":"com\\\\.apple\\\\.Safari"},{"type":"staticButton","title":"Empty","matchAppId":""}]
        """)
        XCTAssertEqual(doc.items[0].matchAppIdPattern, "com\\.apple\\.Safari")
        XCTAssertNil(doc.items[1].matchAppIdPattern)
    }

    func testRelocateWithinZoneAcrossZonesGroupsAndEscapeConstraint() throws {
        let doc = try load("""
        [
          {"type":"escape"},
          {"type":"staticButton","title":"L1","align":"left"},
          {"type":"staticButton","title":"R1","align":"right"},
          {"type":"staticButton","title":"R2","align":"right"},
          {"type":"group","title":"G","align":"right","items":[
            {"type":"staticButton","title":"G1"},
            {"type":"staticButton","title":"G2"}
          ]}
        ]
        """)
        let esc = doc.items[0].id
        let l1 = doc.items[1].id
        let r1 = doc.items[2].id
        let r2 = doc.items[3].id
        let group = doc.items[4].id
        let g1 = try XCTUnwrap(doc.items[4].children?[0].id)
        let g2 = try XCTUnwrap(doc.items[4].children?[1].id)

        // No-op drops leave document clean.
        XCTAssertFalse(doc.relocate(id: r1, to: .right, before: r1))
        XCTAssertFalse(doc.relocate(id: r1, to: .right, before: r2))
        XCTAssertFalse(doc.relocate(id: group, to: .right, before: nil))
        XCTAssertFalse(doc.isDirty)

        // Escape cannot move out of left, but can reorder within left.
        XCTAssertFalse(doc.relocate(id: esc, to: .center, before: nil))
        XCTAssertFalse(doc.relocate(id: esc, to: .right, before: r1))
        XCTAssertFalse(doc.isDirty)
        XCTAssertTrue(doc.relocate(id: esc, to: .left, before: nil))
        XCTAssertEqual(doc.items(in: .left).map(\.id), [l1, esc])

        // Reorder within right, move across zones into empty center, then into left.
        XCTAssertTrue(doc.relocate(id: r2, to: .right, before: r1))
        XCTAssertEqual(doc.items(in: .right).map(\.id), [r2, r1, group])
        XCTAssertTrue(doc.relocate(id: r1, to: .center, before: nil))
        XCTAssertEqual(doc.items(in: .center).map(\.id), [r1])
        XCTAssertEqual(doc.item(withID: r1)?.align, .center)
        XCTAssertTrue(doc.relocate(id: r1, to: .left, before: esc))
        XCTAssertEqual(doc.items(in: .left).map(\.id), [l1, r1, esc])

        // Reorder children inside a group.
        XCTAssertTrue(doc.relocate(id: g2, to: .center, before: g1, inGroup: group))
        XCTAssertEqual(doc.item(withID: group)?.children?.map(\.id), [g2, g1])
    }

    func testPreviewDropResolverHandlesReorderEmptyZonesAndFixedEscape() {
        let l1 = UUID(), l2 = UUID(), r1 = UUID(), r2 = UUID()
        let leftZone = CGRect(x: 0, y: 0, width: 120, height: 30)
        let rightZone = CGRect(x: 420, y: 0, width: 180, height: 30)
        let leftSlots = [
            PreviewDropSlot(id: l1, frame: CGRect(x: 0, y: 0, width: 56, height: 30)),
            PreviewDropSlot(id: l2, frame: CGRect(x: 64, y: 0, width: 56, height: 30)),
        ]
        let rightSlots = [
            PreviewDropSlot(id: r1, frame: CGRect(x: 420, y: 0, width: 80, height: 30)),
            PreviewDropSlot(id: r2, frame: CGRect(x: 508, y: 0, width: 80, height: 30)),
        ]

        let noop = PreviewDropResolver.resolve(
            cursorX: 520, appWidth: 600, draggedID: r2, draggedAlign: .right, hasFixedAlign: false,
            leftZone: leftZone, centerZone: .zero, rightZone: rightZone,
            leftSlots: leftSlots, centerSlots: [], rightSlots: rightSlots
        )
        XCTAssertEqual(noop?.align, .right)
        XCTAssertEqual(noop?.isNoOp, true)

        let beforeR1 = PreviewDropResolver.resolve(
            cursorX: 430, appWidth: 600, draggedID: r2, draggedAlign: .right, hasFixedAlign: false,
            leftZone: leftZone, centerZone: .zero, rightZone: rightZone,
            leftSlots: leftSlots, centerSlots: [], rightSlots: rightSlots
        )
        XCTAssertEqual(beforeR1?.beforeItemID, r1)
        XCTAssertEqual(beforeR1?.isNoOp, false)

        let intoCenter = PreviewDropResolver.resolve(
            cursorX: 270, appWidth: 600, draggedID: r2, draggedAlign: .right, hasFixedAlign: false,
            leftZone: leftZone, centerZone: .zero, rightZone: rightZone,
            leftSlots: leftSlots, centerSlots: [], rightSlots: rightSlots
        )
        XCTAssertEqual(intoCenter?.align, .center)
        XCTAssertNil(intoCenter?.beforeItemID)
        XCTAssertNotNil(intoCenter?.emptyZoneHighlight)

        let betweenLeft = PreviewDropResolver.resolve(
            cursorX: 60, appWidth: 600, draggedID: r2, draggedAlign: .right, hasFixedAlign: false,
            leftZone: leftZone, centerZone: .zero, rightZone: rightZone,
            leftSlots: leftSlots, centerSlots: [], rightSlots: rightSlots
        )
        XCTAssertEqual(betweenLeft?.beforeItemID, l2)
        XCTAssertEqual(betweenLeft?.indicatorX, 60)

        let escOverRight = PreviewDropResolver.resolve(
            cursorX: 500, appWidth: 600, draggedID: l1, draggedAlign: .left, hasFixedAlign: true,
            leftZone: leftZone, centerZone: .zero, rightZone: rightZone,
            leftSlots: leftSlots, centerSlots: [], rightSlots: rightSlots
        )
        XCTAssertEqual(escOverRight?.align, .left)
        XCTAssertEqual(escOverRight?.constrainedToFixedAlign, true)
    }

    func testPomodoroDurationSafeFormatting() {
        let fallback = PomodoroDuration.defaultWork
        for duration in [1e20, -1e20, Double(Int.max), .infinity, .nan] {
            let seconds = PomodoroDuration.seconds(duration, fallback: fallback)
            XCTAssertEqual(PomodoroDuration.display(seconds), "25:00")
        }
        XCTAssertEqual(PomodoroDuration.display(PomodoroDuration.seconds(125.9, fallback: fallback)), "02:05")
        XCTAssertEqual(PomodoroDuration.display(PomodoroDuration.seconds(-1, fallback: fallback)), "00:00")
    }

    func testPreviewSlidePlannerSameZoneCrossZoneAndAnchors() {
        let a = UUID(), b = UUID(), c = UUID()
        let rightSlots = [
            PreviewDropSlot(id: a, frame: CGRect(x: 400, y: 0, width: 50, height: 30)),
            PreviewDropSlot(id: b, frame: CGRect(x: 458, y: 0, width: 32, height: 30)),
            PreviewDropSlot(id: c, frame: CGRect(x: 498, y: 0, width: 46, height: 30)),
        ]

        // Same-zone slide
        let sameZoneTarget = PreviewDropTarget(align: .right, beforeItemID: c, indicatorX: 494, emptyZoneHighlight: nil, isNoOp: false, constrainedToFixedAlign: false)
        let samePlan = PreviewSlidePlanner.plan(
            align: .right, slots: rightSlots, spacing: 8,
            draggedID: a, draggedWidth: 50, draggedAlign: .right,
            target: sameZoneTarget, availableLeadingRoom: 100, availableTrailingRoom: 0
        )
        XCTAssertEqual(samePlan.offsets[b], -58)
        XCTAssertEqual(samePlan.offsets[c], 0)
        XCTAssertEqual(samePlan.gapRectInApplication, CGRect(x: 440, y: 0, width: 50, height: 30))

        // No-op keeps resting frame
        let noopTarget = PreviewDropTarget(align: .right, beforeItemID: b, indicatorX: 454, emptyZoneHighlight: nil, isNoOp: true, constrainedToFixedAlign: false)
        let noopPlan = PreviewSlidePlanner.plan(
            align: .right, slots: rightSlots, spacing: 8,
            draggedID: a, draggedWidth: 50, draggedAlign: .right,
            target: noopTarget, availableLeadingRoom: 100, availableTrailingRoom: 0
        )
        XCTAssertTrue(noopPlan.offsets.isEmpty)
        XCTAssertEqual(noopPlan.gapRectInApplication, rightSlots[0].frame)

        // Cross-zone source & target
        let crossToLeft = PreviewDropTarget(align: .left, beforeItemID: nil, indicatorX: 120, emptyZoneHighlight: nil, isNoOp: false, constrainedToFixedAlign: false)
        let sourcePlan = PreviewSlidePlanner.plan(
            align: .right, slots: rightSlots, spacing: 8,
            draggedID: b, draggedWidth: 32, draggedAlign: .right,
            target: crossToLeft, availableLeadingRoom: 100, availableTrailingRoom: 0
        )
        XCTAssertEqual(sourcePlan.offsets[a], 40)
        XCTAssertEqual(sourcePlan.offsets[c], 0)
        XCTAssertNil(sourcePlan.gapRectInApplication)

        let l1 = UUID(), l2 = UUID()
        let leftSlots = [
            PreviewDropSlot(id: l1, frame: CGRect(x: 0, y: 0, width: 60, height: 30)),
            PreviewDropSlot(id: l2, frame: CGRect(x: 68, y: 0, width: 50, height: 30)),
        ]
        let intoLeftBeforeL2 = PreviewDropTarget(align: .left, beforeItemID: l2, indicatorX: 64, emptyZoneHighlight: nil, isNoOp: false, constrainedToFixedAlign: false)
        let targetPlan = PreviewSlidePlanner.plan(
            align: .left, slots: leftSlots, spacing: 8,
            draggedID: a, draggedWidth: 40, draggedAlign: .right,
            target: intoLeftBeforeL2, availableLeadingRoom: 0, availableTrailingRoom: 120
        )
        XCTAssertEqual(targetPlan.offsets[l1], 0)
        XCTAssertEqual(targetPlan.offsets[l2], 48)
        XCTAssertEqual(targetPlan.gapRectInApplication, CGRect(x: 68, y: 0, width: 40, height: 30))
        XCTAssertEqual(targetPlan.expandTrailing, 48)

        // Right-aligned & center-aligned anchors plus empty-zone highlight
        let first = UUID(), second = UUID(), dragged = UUID()
        let anchorSlots = [
            PreviewDropSlot(id: first, frame: CGRect(x: 100, y: 0, width: 36, height: 30)),
            PreviewDropSlot(id: second, frame: CGRect(x: 144, y: 0, width: 52, height: 30)),
        ]
        func plan(_ align: PresetAlign, before: UUID?, leading: CGFloat, trailing: CGFloat,
                  in slots: [PreviewDropSlot], highlight: CGRect? = nil) -> PreviewZoneSlideResult {
            let target = PreviewDropTarget(align: align, beforeItemID: before, indicatorX: 0,
                                           emptyZoneHighlight: highlight, isNoOp: false, constrainedToFixedAlign: false)
            return PreviewSlidePlanner.plan(
                align: align, slots: slots, spacing: 8, draggedID: dragged, draggedWidth: 40,
                draggedAlign: .left, target: target, availableLeadingRoom: leading, availableTrailingRoom: trailing
            )
        }
        let right = plan(.right, before: nil, leading: 5, trailing: 0, in: anchorSlots)
        XCTAssertEqual(right.offsets, [first: -48, second: -48])
        XCTAssertEqual(right.gapRectInApplication, CGRect(x: 156, y: 0, width: 40, height: 30))
        XCTAssertEqual(right.expandLeading, 5)
        XCTAssertEqual(plan(.right, before: UUID(), leading: 5, trailing: 0, in: anchorSlots), right)

        let center = plan(.center, before: first, leading: 3, trailing: 12, in: anchorSlots)
        XCTAssertEqual(center.offsets, [first: 24, second: 24])
        XCTAssertEqual(center.gapRectInApplication, CGRect(x: 76, y: 0, width: 40, height: 30))
        XCTAssertEqual(center.expandLeading, 3)
        XCTAssertEqual(center.expandTrailing, 12)

        let highlight = CGRect(x: 9, y: 0, width: 25, height: 30)
        XCTAssertEqual(
            plan(.center, before: nil, leading: 20, trailing: 20, in: [], highlight: highlight),
            PreviewZoneSlideResult(offsets: [:], gapRectInApplication: highlight, expandLeading: 0, expandTrailing: 0)
        )
    }

    func testCenterSeparatorPlannerInsertsOnlyAtGroupBoundaries() {
        XCTAssertEqual(CenterSeparatorPlanner.separatorInsertionIndices(isAppSpecific: []), [])
        XCTAssertEqual(CenterSeparatorPlanner.separatorInsertionIndices(isAppSpecific: [false, false, false]), [])
        XCTAssertEqual(CenterSeparatorPlanner.separatorInsertionIndices(isAppSpecific: [true, true]), [])
        XCTAssertEqual(CenterSeparatorPlanner.separatorInsertionIndices(isAppSpecific: [false, false, true, true]), [2])
        XCTAssertEqual(CenterSeparatorPlanner.separatorInsertionIndices(isAppSpecific: [false, true, false]), [1, 2])
    }
}
