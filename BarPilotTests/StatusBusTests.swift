import Combine
import Darwin
import XCTest

final class StatusBusTests: XCTestCase {
    private var cancellables: Set<AnyCancellable> = []

    override func tearDown() {
        cancellables.removeAll()
        super.tearDown()
    }

    private func tempSocketPath() -> String {
        // Keep path well under sockaddr_un.sun_path limit (104 bytes on macOS).
        "/tmp/bp-bus-\(UUID().uuidString.prefix(8)).sock"
    }

    private func send(line: String, to socketPath: String) throws {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(fd, 0)
        defer { Darwin.close(fd) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(socketPath.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        XCTAssertLessThan(bytes.count, maxLen)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { cString in
                for (index, byte) in bytes.enumerated() {
                    cString[index] = CChar(bitPattern: byte)
                }
                cString[bytes.count] = 0
            }
        }

        let rc = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        XCTAssertEqual(rc, 0, "connect() failed: \(String(cString: strerror(errno)))")

        let data = Array(line.utf8)
        let written = data.withUnsafeBytes { raw in
            Darwin.send(fd, raw.baseAddress, raw.count, 0)
        }
        XCTAssertEqual(written, data.count)
    }

    func testServerReplacesStaleSocketReceivesJSONAndUnlinksOnStop() throws {
        let path = tempSocketPath()
        defer { Darwin.unlink(path) }

        // Simulate stale leftover file at socket path.
        try Data("stale".utf8).write(to: URL(fileURLWithPath: path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        let store = StatusBusStore()
        let server = StatusBusServer(socketPath: path, store: store)
        XCTAssertTrue(server.start())
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        // Stopping an unstarted server sharing the same path must not unlink the active socket.
        let unstarted = StatusBusServer(socketPath: path, store: store)
        unstarted.stop()
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        let workingExp = expectation(description: "received working")
        store.publisher
            .dropFirst()
            .filter { $0.state == .working }
            .sink { snapshot in
                XCTAssertEqual(snapshot.label, "正在处理任务")
                XCTAssertEqual(snapshot.app, "com.microsoft.VSCode")
                workingExp.fulfill()
            }
            .store(in: &cancellables)

        try send(line: "not json\n", to: path)
        try send(line: #"{"state":"working","label":"正在处理任务","app":"com.microsoft.VSCode","ttl":30}"# + "\n", to: path)
        wait(for: [workingExp], timeout: 2.0)

        // Also verify payload without trailing newline is processed on EOF.
        let errorExp = expectation(description: "received error")
        store.publisher
            .dropFirst()
            .filter { $0.state == .error }
            .sink { snapshot in
                XCTAssertEqual(snapshot.label, "构建失败")
                errorExp.fulfill()
            }
            .store(in: &cancellables)

        try send(line: #"{"state":"error","label":"构建失败"}"#, to: path)
        wait(for: [errorExp], timeout: 2.0)

        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testDoneDefaultsToFourSecondTTLAndExpiresToIdle() {
        XCTAssertEqual(StatusBusStore.defaultDoneTTL, 4.0)

        let store = StatusBusStore(doneTTL: 0.1)
        let expired = expectation(description: "done expires to idle")

        store.publisher
            .dropFirst()
            .sink { snapshot in
                if snapshot.state == .idle {
                    expired.fulfill()
                }
            }
            .store(in: &cancellables)

        store.update(state: .done, label: "OK")
        XCTAssertEqual(store.snapshot.state, .done)
        wait(for: [expired], timeout: 1.5)
        XCTAssertEqual(store.snapshot.state, .idle)
    }

    func testNewerStateCancelsPreviousTTLTimer() {
        let store = StatusBusStore(doneTTL: 4.0)
        store.update(state: .working, label: "First", ttl: 0.08)
        store.update(state: .waiting, label: "Second", ttl: nil)

        let check = expectation(description: "still waiting after first TTL")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            XCTAssertEqual(store.snapshot.state, .waiting)
            XCTAssertEqual(store.snapshot.label, "Second")
            check.fulfill()
        }
        wait(for: [check], timeout: 1.0)
    }
}
