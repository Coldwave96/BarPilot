import XCTest

final class PresetDocumentTests: XCTestCase {
    private var directory: URL!

    /// "exitTouchbar" and "close" are normally registered by TouchBarController, which is not
    /// linked into the logic-test bundle. Only stub those two so built-in icon buttons stay intact.
    private static let registerStubs: Void = {
        for name in ["exitTouchbar", "close"] {
            SupportedTypesHolder.sharedInstance.register(
                typename: name,
                item: .staticButton(title: ""),
                actions: [],
                legacyAction: .none,
                legacyLongAction: .none
            )
        }
    }()

    override func setUpWithError() throws {
        _ = PresetDocumentTests.registerStubs
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("BarPilotTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private var fileURL: URL { directory.appendingPathComponent("items.json") }
    private var backupURL: URL { directory.appendingPathComponent("items.backup.json") }
    private var defaultPresetURL: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("BarPilot/defaultPreset.json")
    }

    private func write(_ text: String) throws { try text.write(to: fileURL, atomically: true, encoding: .utf8) }

    private func document(_ text: String) throws -> PresetDocument {
        try write(text)
        let document = PresetDocument(fileURL: fileURL)
        document.load()
        XCTAssertNil(document.loadError)
        return document
    }

    private func types(_ items: [PresetItem]) -> [String] { items.map(\.type) }

    private let sample = """
    [
      { "type": "escape", "align": "left" },
      { "type": "play", "align": "right" },
      { "type": "swipe", "fingers": 3, "direction": "left" },
      { "type": "mute", "align": "left" },
      { "type": "battery" },
      { "type": "cpu", "align": "right" }
    ]
    """

    private let groupSample = """
    [
      { "type": "play" },
      { "type": "group", "title": "g", "items": [ { "type": "mute" }, { "type": "volumeUp" } ], "align": "left" }
    ]
    """

    // MARK: Load

    func testLoadZonesCommentsGroupsUnknownKeysAndErrors() throws {
        let doc = try document(sample)
        XCTAssertEqual(types(doc.items), ["escape", "play", "swipe", "mute", "battery", "cpu"])
        XCTAssertFalse(doc.isDirty)
        XCTAssertEqual(types(doc.items(in: .left)), ["escape", "mute"])
        XCTAssertEqual(types(doc.items(in: .center)), ["battery"]) // omitted align defaults to center
        XCTAssertEqual(types(doc.items(in: .right)), ["play", "cpu"])
        XCTAssertEqual(types(doc.gestures), ["swipe"])

        // Comments and trailing commas
        let commented = try document("// my preset\n[ { \"type\": \"escape\", }, /* x */ ]")
        XCTAssertEqual(types(commented.items), ["escape"])

        // Group children lifting, key order, and nested lookup
        let grouped = try document(groupSample)
        let group = try XCTUnwrap(grouped.items.last)
        XCTAssertNil(group.json["items"])
        XCTAssertEqual(types(group.children ?? []), ["mute", "volumeUp"])
        XCTAssertNil(grouped.items[0].children)
        let child = try XCTUnwrap(group.children?.first)
        XCTAssertEqual(grouped.item(withID: child.id)?.type, "mute")
        let reparsedGroup = try XCTUnwrap(try JSONValue.parse(grouped.serializedText()).arrayValue?.last?.objectValue)
        XCTAssertEqual(reparsedGroup.keys, ["type", "title", "items", "align"])
        XCTAssertEqual(reparsedGroup["items"]?.arrayValue?.count, 2)

        // Unknown keys survive round-trip verbatim
        let unknown = try document(#"[{"type": "escape", "futureKey": {"a": [1, 2.0]}}]"#)
        XCTAssertEqual(try JSONValue.parse(unknown.serializedText()), try JSONValue.parse(#"[{"type": "escape", "futureKey": {"a": [1, 2.0]}}]"#))

        // Load errors and recovery on subsequent valid reload
        let missing = PresetDocument(fileURL: directory.appendingPathComponent("nope.json"))
        missing.load()
        XCTAssertNotNil(missing.loadError)
        XCTAssertTrue(missing.items.isEmpty)

        for bad in ["{}", "[1, 2]", "[{\"type\": \"a\"}, \"x\"]", "[{", "", "[{\"type\":\"group\",\"items\":5}]"] {
            try write(bad)
            let broken = PresetDocument(fileURL: fileURL)
            broken.load()
            XCTAssertNotNil(broken.loadError, bad)
            XCTAssertTrue(broken.items.isEmpty, bad)
            XCTAssertFalse(broken.isDirty, bad)
        }
        try write(sample)
        let recovered = PresetDocument(fileURL: fileURL)
        try write("nonsense")
        recovered.load()
        XCTAssertNotNil(recovered.loadError)
        try write(sample)
        recovered.load()
        XCTAssertNil(recovered.loadError)
        XCTAssertEqual(recovered.items.count, 6)
    }

    // MARK: Validate & save

    func testValidateRejectsInvalidTypesMissingRequiredKeysAndBrokenChildren() throws {
        let doc = try document(sample)
        XCTAssertNil(doc.validate())

        var broken = try XCTUnwrap(doc.items.first)
        broken.json["width"] = .string("wide")
        doc.update(broken)
        XCTAssertNotNil(doc.validate())

        let missingFingers = try document(#"[{"type": "swipe", "direction": "left"}]"#)
        XCTAssertTrue(try XCTUnwrap(missingFingers.validate()).contains("fingers"))

        let brokenChild = try document(#"[{"type": "group", "items": [{"type": "staticButton"}]}]"#)
        XCTAssertTrue(try XCTUnwrap(brokenChild.validate()).contains("title"))

        let missingType = try document(#"[{"align": "left"}]"#)
        XCTAssertNotNil(missingType.validate())
    }

    func testSaveInPlaceNestedCreationAndInvalidRejection() throws {
        let doc = try document(sample)
        let before = try FileManager.default.attributesOfItem(atPath: fileURL.path)[.systemFileNumber] as? Int
        doc.add(type: "cpu", align: .left)
        try doc.save()
        XCTAssertFalse(doc.isDirty)
        XCTAssertNotNil(before)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: fileURL.path)[.systemFileNumber] as? Int, before)
        XCTAssertEqual(try String(contentsOf: fileURL), doc.serializedText())

        // Shrinking must preserve inode and leave no trailing garbage.
        doc.remove(id: try XCTUnwrap(doc.items.first).id)
        doc.remove(id: try XCTUnwrap(doc.items.first).id)
        try doc.save()
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: fileURL.path)[.systemFileNumber] as? Int, before)
        XCTAssertNoThrow(try JSONValue.parse(try String(contentsOf: fileURL)))

        // Invalid preset is never written and creates no backup.
        let original = try String(contentsOf: fileURL)
        var broken = try XCTUnwrap(doc.items.first)
        broken.json["width"] = .string("wide")
        doc.update(broken)
        XCTAssertThrowsError(try doc.save())
        XCTAssertEqual(try String(contentsOf: fileURL), original)
        XCTAssertTrue(doc.isDirty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))

        // Creating missing intermediate directories and file.
        let nested = directory.appendingPathComponent("a/b/items.json")
        let nestedDoc = PresetDocument(fileURL: nested)
        nestedDoc.load()
        XCTAssertNotNil(nestedDoc.loadError)
        nestedDoc.add(type: "escape", align: .left)
        try nestedDoc.save()
        XCTAssertEqual(try JSONValue.parse(String(contentsOf: nested)).arrayValue?.count, 1)
        XCTAssertFalse(nestedDoc.isDirty)
    }

    func testSaveRejectsExternalModificationOrDeletionAndKeepsDraft() throws {
        let doc = try document(sample)
        let originalRevision = doc.savedRevision
        doc.add(type: "mute", align: .left)
        let draft = doc.items
        doc.onSaved = { XCTFail("Saving a stale preset must not request a reload") }

        for external in ["[", #"[{"type":"staticButton","title":"Other editor"}]"#] {
            let bytes = Data(external.utf8)
            try bytes.write(to: fileURL)
            XCTAssertThrowsError(try doc.save()) { error in
                XCTAssertEqual(error.localizedDescription, L10n.preview("The preset changed on disk. Reload it before saving."))
            }
            XCTAssertEqual(try Data(contentsOf: fileURL), bytes)
            XCTAssertEqual(doc.items, draft)
            XCTAssertTrue(doc.isDirty)
            XCTAssertEqual(doc.savedRevision, originalRevision)
        }

        try FileManager.default.removeItem(at: fileURL)
        XCTAssertThrowsError(try doc.save())
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertTrue(doc.isDirty)
    }

    func testBackupCreatedOnlyWhenCommentsPresentAndOnlyOnce() throws {
        let plain = try document(sample)
        plain.add(type: "mute", align: .left)
        try plain.save()
        XCTAssertFalse(FileManager.default.fileExists(atPath: backupURL.path))

        let commented = "// keep me\n[ { \"type\": \"escape\" } /* x */ ]\n"
        let doc = try document(commented)
        doc.add(type: "mute", align: .left)
        try doc.save()
        XCTAssertEqual(try String(contentsOf: backupURL), commented)
        XCTAssertFalse(JSONValue.containsComments(try String(contentsOf: fileURL)))

        // A later commented file never overwrites the existing backup.
        try write("// other comment\n[ { \"type\": \"play\" } ]\n")
        doc.load()
        doc.add(type: "mute", align: .left)
        try doc.save()
        XCTAssertEqual(try String(contentsOf: backupURL), commented)
    }

    func testOnSavedDispatchesToMainQueueEvenFromBackgroundSave() throws {
        let doc = try document(sample)
        let called = expectation(description: "onSaved")
        doc.onSaved = {
            XCTAssertTrue(Thread.isMainThread)
            called.fulfill()
        }
        doc.add(type: "mute", align: .left)
        DispatchQueue.global(qos: .userInitiated).async {
            do { try doc.save() } catch { XCTFail("Unexpected save error: \(error)") }
        }
        wait(for: [called], timeout: 2)
    }

    // MARK: Editing & isDirty

    func testDirtyTransitionsAndNoOpMove() throws {
        let doc = try document(sample)
        doc.move(in: .left, from: IndexSet(integer: 0), to: 1)
        doc.move(in: .left, from: IndexSet(integer: 0), to: 0)
        XCTAssertFalse(doc.isDirty)

        let id = doc.add(type: "mute", align: .right)
        XCTAssertTrue(doc.isDirty)
        try doc.save()
        XCTAssertFalse(doc.isDirty)

        doc.remove(id: id)
        XCTAssertTrue(doc.isDirty)
        doc.revert()
        XCTAssertFalse(doc.isDirty)
        XCTAssertEqual(doc.items.count, 7)

        let grouped = try document(groupSample)
        let child = try XCTUnwrap(grouped.items.last?.children?.first)
        var edited = child
        edited.json["width"] = .int(90)
        grouped.update(edited)
        XCTAssertTrue(grouped.isDirty)
        XCTAssertEqual(grouped.item(withID: child.id)?.json["width"], .int(90))
    }

    func testAddDuplicateRemoveAndFixedEscapeAlign() throws {
        let doc = try document("[]")
        let timeID = doc.add(type: "timeButton", align: .right)
        XCTAssertEqual(doc.item(withID: timeID)?.align, .right)

        let unknownID = doc.add(type: "futureType", align: .left)
        XCTAssertEqual(doc.item(withID: unknownID)?.json, JSONObject(pairs: [("type", .string("futureType")), ("align", .string("left"))]))

        let swipeID = doc.add(type: "swipe", align: .left)
        XCTAssertNil(doc.item(withID: swipeID)?.json["align"])
        XCTAssertTrue(doc.gestures.contains { $0.id == swipeID })

        // Escape always stays fixed to .left.
        let escID = doc.add(type: "escape", align: .center)
        var esc = try XCTUnwrap(doc.item(withID: escID))
        XCTAssertEqual(esc.align, .left)
        esc.align = .right
        XCTAssertEqual(esc.align, .left)
        XCTAssertNil(esc.json["align"])

        // Group creation, child insertion, and fallback on non-group parent.
        let groupID = doc.add(type: "group", align: .center)
        let childID = doc.add(type: "play", align: .left, intoGroup: groupID)
        XCTAssertNil(doc.item(withID: childID)?.json["align"])
        XCTAssertEqual(doc.item(withID: groupID)?.children?.map(\.id), [childID])
        let orphanID = doc.add(type: "mute", align: .left, intoGroup: UUID())
        XCTAssertEqual(doc.items.last?.id, orphanID)
        let nonGroupID = doc.add(type: "mute", align: .left, intoGroup: orphanID)
        XCTAssertEqual(doc.items.last?.id, nonGroupID)

        // Duplicate group and nested child with unique IDs.
        let groupCopyID = try XCTUnwrap(doc.duplicate(id: groupID))
        let allIDs = (doc.items + doc.items.flatMap { $0.children ?? [] }).map(\.id)
        XCTAssertEqual(Set(allIDs).count, allIDs.count)
        XCTAssertEqual(doc.item(withID: groupCopyID)?.children?.count, 1)

        let childCopyID = try XCTUnwrap(doc.duplicate(id: childID))
        XCTAssertEqual(doc.item(withID: groupID)?.children?.map(\.id), [childID, childCopyID])
        XCTAssertNil(doc.duplicate(id: UUID()))

        // Remove nested child and ignore unknown ID.
        doc.remove(id: childID)
        XCTAssertNil(doc.item(withID: childID))
        XCTAssertEqual(doc.item(withID: groupID)?.children?.map(\.id), [childCopyID])
        let countBefore = doc.items.count
        doc.remove(id: UUID())
        XCTAssertEqual(doc.items.count, countBefore)
    }

    func testMoveWithinZoneAndGroupChildren() throws {
        let doc = try document("""
        [
          {"type": "a1", "align": "left"}, {"type": "r1", "align": "right"}, {"type": "swipe", "fingers": 2, "direction": "left"},
          {"type": "a2", "align": "left"}, {"type": "c1"}, {"type": "a3", "align": "left"}, {"type": "r2", "align": "right"}
        ]
        """)
        doc.move(in: .left, from: IndexSet(integer: 0), to: 3)
        XCTAssertEqual(types(doc.items(in: .left)), ["a2", "a3", "a1"])
        XCTAssertEqual(types(doc.items), ["a2", "r1", "swipe", "a3", "c1", "a1", "r2"])

        doc.move(in: .left, from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(types(doc.items(in: .left)), ["a1", "a2", "a3"])
        XCTAssertEqual(types(doc.items(in: .right)), ["r1", "r2"])
        XCTAssertEqual(types(doc.gestures), ["swipe"])

        doc.move(in: .left, from: IndexSet(integer: 0), to: 2)
        XCTAssertEqual(types(doc.items(in: .left)), ["a2", "a1", "a3"])

        doc.move(in: .left, from: IndexSet([0, 1]), to: 3)
        XCTAssertEqual(types(doc.items(in: .left)), ["a3", "a2", "a1"])

        // Out-of-range moves are ignored safely.
        doc.move(in: .left, from: IndexSet(integer: 9), to: 0)
        doc.move(in: .left, from: IndexSet(integer: 0), to: 99)
        XCTAssertEqual(types(doc.items(in: .left)), ["a2", "a1", "a3"])

        let grouped = try document(#"[{"type": "group", "title": "g", "items": [{"type":"a"},{"type":"b"},{"type":"c"}]}]"#)
        let groupID = try XCTUnwrap(grouped.items.first?.id)
        grouped.moveChildren(ofGroup: groupID, from: IndexSet(integer: 0), to: 3)
        XCTAssertEqual(types(grouped.items[0].children ?? []), ["b", "c", "a"])
        grouped.moveChildren(ofGroup: groupID, from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(types(grouped.items[0].children ?? []), ["a", "b", "c"])
        XCTAssertTrue(grouped.isDirty)
    }

    // MARK: App loader & default preset

    func testAppLoaderPreservesCommentsInsideStringsAndMatchesValidate() throws {
        let text = """
        // a real comment
        [
          { "type": "staticButton", "title": "a // x" },  /* block comment */
          { "type": "shellScriptTitledButton", "source": { "inline": "echo 1, \\"//\\" /* y */" }, "refreshInterval": 5 },
        ]
        """
        let defs = try XCTUnwrap(Data(text.utf8).barItemDefinitions())
        XCTAssertEqual(defs.count, 2)
        guard case .staticButton("a // x") = defs[0].type else { return XCTFail("unexpected first type") }
        guard case let .shellScriptTitledButton(source, _) = defs[1].type else { return XCTFail("unexpected second type") }
        XCTAssertEqual(source.string, "echo 1, \"//\" /* y */")
        XCTAssertNil(Data("[ { \"type\": ".utf8).barItemDefinitions())

        try Data("[]".utf8).write(to: fileURL)
        let doc = PresetDocument(fileURL: fileURL)
        doc.load()
        let id = doc.add(type: "staticButton", align: .center)
        var item = try XCTUnwrap(doc.item(withID: id))
        item.json["title"] = .string("echo a // b /* c */")
        doc.update(item)
        XCTAssertNil(doc.validate())
        try doc.save()
        let savedDefs = try XCTUnwrap(Data(contentsOf: fileURL).barItemDefinitions())
        guard case .staticButton("echo a // b /* c */")? = savedDefs.first?.type else { return XCTFail() }
    }

    func testDefaultPresetLoadsValidatesRoundTripsAndCoveredByCatalog() throws {
        let original = try Data(contentsOf: defaultPresetURL)
        let doc = PresetDocument(fileURL: defaultPresetURL)
        doc.load()
        XCTAssertNil(doc.loadError)
        XCTAssertFalse(doc.isDirty)
        XCTAssertNil(doc.validate())

        let expectedCount = try XCTUnwrap(original.barItemDefinitions()).count
        XCTAssertGreaterThan(expectedCount, 0)
        let decoded = try JSONDecoder().decode([BarItemDefinition].self, from: Data(doc.serializedText().utf8))
        XCTAssertEqual(decoded.count, expectedCount)
        XCTAssertEqual(doc.items.count, expectedCount)

        for item in doc.items + doc.items.flatMap({ $0.children ?? [] }) {
            XCTAssertNotNil(ItemCatalog.info(for: item.type), "defaultPreset.json uses \(item.type)")
        }

        // Round-trip save to a temporary copy preserves exact serialized output.
        try FileManager.default.copyItem(at: defaultPresetURL, to: fileURL)
        let copy = PresetDocument(fileURL: fileURL)
        copy.load()
        try copy.save()
        let reloaded = PresetDocument(fileURL: fileURL)
        reloaded.load()
        XCTAssertEqual(reloaded.serializedText(), copy.serializedText())
    }

    // MARK: Catalog invariants

    func testCatalogDefaultsActionsBorderlessDefaultsAndFieldKeys() throws {
        let ids = ItemCatalog.all.map(\.type)
        XCTAssertEqual(Set(ids).count, ids.count)
        for category in ItemCategory.allCases {
            XCTAssertFalse(ItemCatalog.types(in: category).isEmpty, category.rawValue)
        }
        XCTAssertEqual(ItemCatalog.actionTypes.map(\.action), ["hidKey", "keyPress", "keyCombo", "appleScript", "shellScript", "openUrl"])

        let doc = PresetDocument(fileURL: fileURL)
        for info in ItemCatalog.all {
            let text = JSONValue.array([.object(info.defaultJSON)]).serialized()
            let decoded = try JSONDecoder().decode([BarItemDefinition].self, from: Data(text.utf8))
            XCTAssertEqual(decoded.count, 1, info.type)
            if case let .staticButton(title) = decoded[0].type, title == "unknown" {
                XCTFail("\(info.type): decoder fell back to the 'unknown' button")
            }
            XCTAssertEqual(info.defaultJSON["type"], .string(info.type), info.type)

            let keys = info.fields.map(\.key)
            XCTAssertEqual(Set(keys).count, keys.count, info.type)
            XCTAssertTrue(Set(keys).isDisjoint(with: ["type", "actions", "items"]), info.type)
            doc.add(type: info.type, align: .center)
        }
        XCTAssertNil(doc.validate())

        // Every ActionTypeInfo default JSON decodes cleanly with Action's decoder.
        for actionInfo in ItemCatalog.actionTypes {
            let data = Data(JSONValue.object(actionInfo.defaultJSON(trigger: "singleTap")).serialized().utf8)
            XCTAssertNoThrow(try JSONDecoder().decode(Action.self, from: data), actionInfo.action)
        }

        // Default border visibility matches runtime widgets (borderless widgets return false).
        for borderlessType in ["appleScriptTitledButton", "bluetoothBattery", "airpodsBattery", "eject", "sidecar"] {
            let json = JSONObject(pairs: [("type", .string(borderlessType))])
            XCTAssertFalse(PresetItem.showsBorder(in: json), "\(borderlessType) should default to borderless")
        }
        let iconGroup = JSONObject(pairs: [("type", .string("group")), ("style", .string("icon"))])
        XCTAssertFalse(PresetItem.showsBorder(in: iconGroup))
        let textGroup = JSONObject(pairs: [("type", .string("group")), ("style", .string("text"))])
        XCTAssertTrue(PresetItem.showsBorder(in: textGroup))
        let button = JSONObject(pairs: [("type", .string("staticButton")), ("title", .string("Hi"))])
        XCTAssertTrue(PresetItem.showsBorder(in: button))
    }
}
