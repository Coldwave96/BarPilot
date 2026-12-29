import XCTest

final class VolumeEjectorTests: XCTestCase {
    private typealias Volume = VolumeEjector.Volume
    private let ssd = Volume(name: "T7", path: "/Volumes/T7")
    private let xcodeData = Volume(name: "XcodeData", path: "/Volumes/XcodeData")
    private let stick = Volume(name: "Stick", path: "/Volumes/Stick")
    private var images: [VolumeEjector.DiskImage] {
        [.init(imagePath: "/Volumes/T7/Developer/Mac-Auslagerung/XcodeData.sparsebundle", mountPoints: ["/Volumes/XcodeData"])]
    }

    private func plan(_ names: [String], mounted: [Volume]? = nil) -> [String] {
        VolumeEjector.plan(names: names, mounted: mounted ?? [ssd, xcodeData, stick], images: images).map(\.name)
    }

    func testPlanOrdersHostedImagesBeforeDriveAndRespectsBoundaries() throws {
        XCTAssertEqual(plan(["T7", "XcodeData"]), ["XcodeData", "T7"])
        XCTAssertEqual(plan(["XcodeData", "T7"]), ["XcodeData", "T7"])
        XCTAssertEqual(plan(["T7"]), ["XcodeData", "T7"])
        XCTAssertEqual(plan(["XcodeData"]), ["XcodeData"])
        XCTAssertEqual(plan(["T7", "XcodeData"], mounted: [stick]), [])

        let all = plan([])
        XCTAssertEqual(Set(all), ["T7", "XcodeData", "Stick"])
        XCTAssertLessThan(try XCTUnwrap(all.firstIndex(of: "XcodeData")), try XCTUnwrap(all.firstIndex(of: "T7")))

        // "/Volumes/T7 Backup/..." must not match "/Volumes/T7".
        let other = Volume(name: "T7 Backup", path: "/Volumes/T7 Backup")
        let otherImage = VolumeEjector.DiskImage(imagePath: "/Volumes/T7 Backup/x.dmg", mountPoints: ["/Volumes/XcodeData"])
        let result = VolumeEjector.plan(names: ["T7"], mounted: [ssd, other, xcodeData], images: [otherImage]).map(\.name)
        XCTAssertEqual(result, ["T7"])
    }

    func testParsesHdiutilInfo() throws {
        let plist: [String: Any] = ["images": [
            ["image-path": "/Volumes/T7/a.sparsebundle",
             "system-entities": [["dev-entry": "/dev/disk12"], ["dev-entry": "/dev/disk12s1", "mount-point": "/Volumes/XcodeData"]]],
            ["system-entities": []],
        ]]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        XCTAssertEqual(VolumeEjector.parseDiskImages(plist: data),
                       [.init(imagePath: "/Volumes/T7/a.sparsebundle", mountPoints: ["/Volumes/XcodeData"], device: "/dev/disk12")])
    }

    func testVolumeKindDetectionAndWholeDisk() {
        let usb: [String: Any] = ["DeviceIdentifier": "disk8s1", "ParentWholeDisk": "disk8", "BusProtocol": "USB"]
        let apfsImage: [String: Any] = ["DeviceIdentifier": "disk12s1", "ParentWholeDisk": "disk12", "BusProtocol": "Disk Image",
                                        "APFSPhysicalStores": [["APFSPhysicalStore": "disk11s2"]]]
        let apfsDrive: [String: Any] = ["ParentWholeDisk": "disk9", "BusProtocol": "Thunderbolt",
                                        "APFSPhysicalStores": [["APFSPhysicalStore": "disk8s2"]]]

        XCTAssertEqual(VolumeEjector.kind(diskutilInfo: usb, isLocal: true), .drive(disk: "disk8"))
        XCTAssertEqual(VolumeEjector.kind(diskutilInfo: apfsImage, isLocal: true), .diskImage(disk: "disk11"))
        XCTAssertEqual(VolumeEjector.kind(diskutilInfo: apfsDrive, isLocal: true), .drive(disk: "disk8"))
        XCTAssertEqual(VolumeEjector.kind(diskutilInfo: nil, isLocal: false), .network)
        XCTAssertEqual(VolumeEjector.kind(diskutilInfo: nil, isLocal: true), .unknown)
        XCTAssertEqual(VolumeEjector.wholeDisk("disk11s2"), "disk11")
        XCTAssertEqual(VolumeEjector.wholeDisk("disk3s3s1"), "disk3")
    }

    func testActionsForDrivesPartitionsImagesAndShares() {
        let t7 = Volume(name: "T7", path: "/Volumes/T7", kind: .drive(disk: "disk8"))
        let data = Volume(name: "XcodeData", path: "/Volumes/XcodeData", kind: .diskImage(disk: "disk11"))
        XCTAssertEqual(VolumeEjector.actions(for: [data, t7], mounted: [t7, data]),
                       [.detachImage(disk: "disk11"), .ejectDrive(disk: "disk8")])

        let a = Volume(name: "A", path: "/Volumes/A", kind: .drive(disk: "disk8"))
        let b = Volume(name: "B", path: "/Volumes/B", kind: .drive(disk: "disk8"))
        XCTAssertEqual(VolumeEjector.actions(for: [a], mounted: [a, b]), [.unmountVolume])
        XCTAssertEqual(VolumeEjector.actions(for: [a, b], mounted: [a, b]), [.unmountVolume, .ejectDrive(disk: "disk8")])

        let share = Volume(name: "NAS", path: "/Volumes/NAS", kind: .network)
        let odd = Volume(name: "Odd", path: "/Volumes/Odd", kind: .unknown)
        XCTAssertEqual(VolumeEjector.actions(for: [share, odd], mounted: [share, odd]), [.unmountShare, .unmountVolume])
    }

    func testMountPointAndGoneDetection() {
        XCTAssertTrue(VolumeEjector.isMountPoint("/"))
        XCTAssertFalse(VolumeEjector.isMountPoint("/System/Library"))
        XCTAssertFalse(VolumeEjector.isMountPoint("/Volumes/BarPilot-not-mounted-\(UUID().uuidString)"))

        let gone = Volume(name: "XcodeData", path: "/Volumes/BarPilot-gone-\(UUID().uuidString)")
        XCTAssertTrue(VolumeEjector.isGone(gone, imagePath: "/nonexistent/\(UUID().uuidString).sparsebundle"))
        XCTAssertFalse(VolumeEjector.isGone(Volume(name: "root", path: "/"), imagePath: nil))
    }

    func testParsesBusyProcessBlockerFromDiskutilOutput() throws {
        let imageMsg = """
        Unmount of disk11 failed: at least one volume could not be unmounted
        Unmount was dissented by PID 60972 (/Users/louitz/.local/bin/uv)
        Dissenter parent PPID 60971 (/Applications/Claude.app/Contents/Helpers/disclaimer)
        """
        let imageBlocker = try XCTUnwrap(VolumeEjector.blocker(in: imageMsg))
        XCTAssertEqual(imageBlocker.pid, 60972)
        XCTAssertEqual(imageBlocker.path, "/Users/louitz/.local/bin/uv")
        XCTAssertEqual(imageBlocker.name, "uv")
        XCTAssertEqual(imageBlocker.appName, "Claude")

        let volumeMsg = """
        Volume BarPilotBusy on disk14s1 failed to unmount: dissented by PID 62744 (/bin/bash)
        Dissenter parent PPID 62724 (/bin/zsh)
        """
        let volumeBlocker = try XCTUnwrap(VolumeEjector.blocker(in: volumeMsg))
        XCTAssertEqual(volumeBlocker.pid, 62744)
        XCTAssertEqual(volumeBlocker.name, "bash")
        XCTAssertNil(volumeBlocker.appName)

        XCTAssertNil(VolumeEjector.blocker(in: "umount(/Volumes/Share): Resource busy -- try 'diskutil unmount'"))
    }

    func testMayQuitGuardsSystemAndOtherUsersProcesses() {
        let me = getuid()
        func blocker(_ path: String, pid: pid_t = 4242) -> VolumeEjector.Blocker {
            .init(pid: pid, path: path, parentPath: nil)
        }
        XCTAssertTrue(VolumeEjector.mayQuit(blocker("/Users/me/.local/bin/uv"), owner: me))
        XCTAssertTrue(VolumeEjector.mayQuit(blocker("/bin/bash"), owner: me))
        XCTAssertFalse(VolumeEjector.mayQuit(blocker("/Users/me/.local/bin/uv"), owner: 0), "root's process")
        XCTAssertFalse(VolumeEjector.mayQuit(blocker("/System/Library/CoreServices/Finder.app/Contents/MacOS/Finder"), owner: me))
        XCTAssertFalse(VolumeEjector.mayQuit(blocker("/usr/libexec/lsd"), owner: me))
        XCTAssertFalse(VolumeEjector.mayQuit(blocker("/bin/bash", pid: 1), owner: me), "launchd")
        XCTAssertFalse(VolumeEjector.mayQuit(blocker("/x/BarPilot", pid: getpid()), owner: me), "BarPilot itself")
    }

    func testQuittingEndsProcessAndChildrenAndHandlesAlreadyExitedPID() throws {
        // Already-exited PID is not an error.
        let gone = VolumeEjector.Blocker(pid: 99999, path: "/nonexistent/tool", parentPath: nil)
        XCTAssertTrue(VolumeEjector.quit(gone))

        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", "/bin/sleep 60 & wait"]
        try shell.run()
        var children: [pid_t] = []
        defer {
            for pid in children { kill(pid, SIGKILL) }
            if shell.isRunning { shell.terminate() }
        }

        let deadline = Date().addingTimeInterval(2.0)
        while children.isEmpty && Date() < deadline {
            children = VolumeEjector.descendants(of: shell.processIdentifier)
            if children.isEmpty { Thread.sleep(forTimeInterval: 0.02) }
        }
        XCTAssertEqual(children.count, 1)

        let path = try XCTUnwrap(VolumeEjector.executablePath(of: shell.processIdentifier))
        let blocker = VolumeEjector.Blocker(pid: shell.processIdentifier, path: path, parentPath: nil)
        XCTAssertTrue(VolumeEjector.quit(blocker))
        shell.waitUntilExit()
        XCTAssertTrue(children.allSatisfy { kill($0, 0) != 0 }, "the child is gone too")
    }
}
