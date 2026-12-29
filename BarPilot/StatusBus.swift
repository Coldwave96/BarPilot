//
//  StatusBus.swift
//  BarPilot
//
//  Local status bus receiving single-line JSON messages over a Unix domain socket,
//  supporting multi-source concurrency with deterministic priority arbitration.
//

import Combine
import Darwin
import Foundation

enum PilotState: String, Codable, CaseIterable, Equatable {
    case idle
    case working
    case waiting
    case done
    case error

    /// Arbitration priority: waiting > error > working > done > idle.
    var priority: Int {
        switch self {
        case .idle: return 0
        case .done: return 1
        case .working: return 2
        case .error: return 3
        case .waiting: return 4
        }
    }
}

struct StatusBusPayload: Decodable, Equatable {
    let state: PilotState
    let label: String?
    let app: String?
    let ttl: TimeInterval?
    let source: String?

    init(
        state: PilotState,
        label: String? = nil,
        app: String? = nil,
        ttl: TimeInterval? = nil,
        source: String? = nil
    ) {
        self.state = state
        self.label = label
        self.app = app
        self.ttl = ttl
        self.source = source
    }
}

struct StatusBusSnapshot: Equatable {
    static let defaultSource = "default"

    let state: PilotState
    let label: String?
    let app: String?
    let source: String

    static let idle = StatusBusSnapshot(
        state: .idle,
        label: nil,
        app: nil,
        source: defaultSource
    )
}

/// Thread-safe in-memory state store publishing PilotPet status snapshots on the main queue.
/// Multiple concurrent producers can isolate their lifecycle by setting `source`.
final class StatusBusStore {
    static let shared = StatusBusStore()
    static let defaultDoneTTL: TimeInterval = 4.0
    static let defaultSource = StatusBusSnapshot.defaultSource
    private static let maxActiveSources = 64

    private struct SourceEntry {
        let snapshot: StatusBusSnapshot
        let sequence: UInt64
        let ttlWorkItem: DispatchWorkItem?
        let processExitSource: DispatchSourceProcess?

        func cancelExpiration() {
            ttlWorkItem?.cancel()
            processExitSource?.cancel()
        }
    }

    private let tasks = CurrentValueSubject<[StatusBusSnapshot], Never>([])
    private let taskSuccess = PassthroughSubject<Void, Never>()

    var snapshot: StatusBusSnapshot { tasks.value.first ?? .idle }

    var publisher: AnyPublisher<StatusBusSnapshot, Never> {
        tasks.map { $0.first ?? .idle }.removeDuplicates().eraseToAnyPublisher()
    }

    var tasksPublisher: AnyPublisher<[StatusBusSnapshot], Never> {
        tasks.eraseToAnyPublisher()
    }

    var taskSuccessPublisher: AnyPublisher<Void, Never> {
        taskSuccess.eraseToAnyPublisher()
    }

    var activeSources: [String] {
        tasks.value.map(\.source).sorted()
    }

    private let doneTTL: TimeInterval
    private var entries: [String: SourceEntry] = [:]
    private var sequenceCounter: UInt64 = 0

    init(doneTTL: TimeInterval = StatusBusStore.defaultDoneTTL) {
        self.doneTTL = doneTTL
    }

    func apply(_ payload: StatusBusPayload) {
        update(
            state: payload.state,
            label: payload.label,
            app: payload.app,
            ttl: payload.ttl,
            source: payload.source
        )
    }

    func update(
        state: PilotState,
        label: String? = nil,
        app: String? = nil,
        ttl: TimeInterval? = nil,
        source: String? = nil
    ) {
        let normalizedSource = Self.normalize(source) ?? Self.defaultSource

        let applyBlock = { [weak self] in
            guard let self else { return }

            if state == .idle {
                guard let removed = self.entries.removeValue(forKey: normalizedSource) else { return }
                removed.cancelExpiration()
                self.recomputeSnapshot()
                return
            }

            self.sequenceCounter &+= 1
            let expectedSequence = self.sequenceCounter

            let expire = { [weak self] in
                guard let self, self.entries[normalizedSource]?.sequence == expectedSequence else { return }
                self.clearSource(normalizedSource)
            }

            let processExitSource: DispatchSourceProcess?
            if state == .working, normalizedSource.hasPrefix("zsh-"),
               let pid = pid_t(normalizedSource.dropFirst(4)), pid > 1 {
                let watcher = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
                watcher.setEventHandler(handler: expire)
                watcher.activate()
                if kill(pid, 0) == -1, errno == ESRCH {
                    watcher.cancel()
                    return
                }
                processExitSource = watcher
            } else {
                processExitSource = nil
            }

            let previous = self.entries.removeValue(forKey: normalizedSource)
            previous?.cancelExpiration()
            if self.entries.count >= Self.maxActiveSources,
               let victim = self.entries.values.min(by: Self.isLowerPriority) {
                victim.cancelExpiration()
                self.entries.removeValue(forKey: victim.snapshot.source)
            }

            let validTTL = ttl.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let lifetime = validTTL ?? (state == .done ? self.doneTTL : 0)
            let ttlWork: DispatchWorkItem?
            if lifetime > 0 {
                let work = DispatchWorkItem(block: expire)
                DispatchQueue.main.asyncAfter(deadline: .now() + lifetime, execute: work)
                ttlWork = work
            } else {
                ttlWork = nil
            }

            self.entries[normalizedSource] = SourceEntry(
                snapshot: StatusBusSnapshot(state: state, label: Self.normalize(label), app: Self.normalize(app), source: normalizedSource),
                sequence: expectedSequence,
                ttlWorkItem: ttlWork,
                processExitSource: processExitSource
            )

            if state == .done, normalizedSource != "preview",
               previous?.snapshot.state == .working || previous?.snapshot.state == .waiting {
                self.taskSuccess.send()
            }
            self.recomputeSnapshot()
        }

        if Thread.isMainThread {
            applyBlock()
        } else {
            DispatchQueue.main.async(execute: applyBlock)
        }
    }

    func clearSource(_ source: String) {
        update(state: .idle, source: source)
    }

    /// Clears all active sources and resets the displayed status immediately to idle.
    func resetToIdle() {
        let clearBlock = { [weak self] in
            guard let self else { return }
            for entry in self.entries.values {
                entry.cancelExpiration()
            }
            self.entries.removeAll()
            self.recomputeSnapshot()
        }

        if Thread.isMainThread {
            clearBlock()
        } else {
            DispatchQueue.main.async(execute: clearBlock)
        }
    }

    private static func isLowerPriority(_ lhs: SourceEntry, _ rhs: SourceEntry) -> Bool {
        if lhs.snapshot.state != rhs.snapshot.state {
            return lhs.snapshot.state.priority < rhs.snapshot.state.priority
        }
        return lhs.sequence < rhs.sequence
    }

    private func recomputeSnapshot() {
        let nextTasks = entries.values.sorted { Self.isLowerPriority($1, $0) }.map(\.snapshot)
        if nextTasks != tasks.value { tasks.send(nextTasks) }
    }

    private static func normalize(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    deinit {
        for entry in entries.values {
            entry.cancelExpiration()
        }
    }
}

/// Listens on a Unix domain socket for newline-delimited JSON status updates.
final class StatusBusServer {
    static let defaultSocketPath: String = AppPaths.statusBusSocketPath

    static let shared = StatusBusServer()

    let socketPath: String
    private let store: StatusBusStore
    private let queue = DispatchQueue(label: "com.coldwave96.BarPilot.statusbus", qos: .utility)
    private static let queueKey = DispatchSpecificKey<ObjectIdentifier>()
    private let maxClientBufferBytes = 65_536
    private let decoder = JSONDecoder()
    private var readBuffer = [UInt8](repeating: 0, count: 4096)

    private var listenSource: DispatchSourceRead?
    private var clientSources: [Int32: DispatchSourceRead] = [:]
    private var clientBuffers: [Int32: Data] = [:]
    private var isRunning = false

    init(socketPath: String = StatusBusServer.defaultSocketPath, store: StatusBusStore = .shared) {
        self.socketPath = socketPath
        self.store = store
        queue.setSpecific(key: Self.queueKey, value: ObjectIdentifier(self))
    }

    private func onQueue<T>(_ body: () -> T) -> T {
        if DispatchQueue.getSpecific(key: Self.queueKey) == ObjectIdentifier(self) {
            return body()
        }
        return queue.sync(execute: body)
    }

    @discardableResult
    func start() -> Bool {
        onQueue {
            if isRunning { return true }
            return startLocked()
        }
    }

    func stop() {
        onQueue {
            stopLocked()
        }
    }

    private func startLocked() -> Bool {
        let directory = (socketPath as NSString).deletingLastPathComponent
        do {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: nil)
        } catch {
            NSLog("BarPilot StatusBus: failed to create directory \(directory): \(error)")
            return false
        }

        var addr = sockaddr_un()
        let maxPathLength = MemoryLayout.size(ofValue: addr.sun_path)
        let pathBytes = Array(socketPath.utf8)
        guard pathBytes.count < maxPathLength else {
            NSLog("BarPilot StatusBus: socket path too long (\(pathBytes.count) >= \(maxPathLength)): \(socketPath)")
            return false
        }

        Darwin.unlink(socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            NSLog("BarPilot StatusBus: socket() failed: \(String(cString: strerror(errno)))")
            return false
        }

        guard setNonBlocking(fd) else {
            Darwin.close(fd)
            return false
        }

        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxPathLength) { cString in
                for (index, byte) in pathBytes.enumerated() {
                    cString[index] = CChar(bitPattern: byte)
                }
                cString[pathBytes.count] = 0
            }
        }

        let addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bindResult = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, addrLen)
            }
        }
        guard bindResult == 0 else {
            NSLog("BarPilot StatusBus: bind() failed at \(socketPath): \(String(cString: strerror(errno)))")
            Darwin.close(fd)
            return false
        }

        Darwin.chmod(socketPath, 0o600)

        guard Darwin.listen(fd, 16) == 0 else {
            NSLog("BarPilot StatusBus: listen() failed: \(String(cString: strerror(errno)))")
            Darwin.close(fd)
            Darwin.unlink(socketPath)
            return false
        }

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingClients(listenFD: fd)
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        listenSource = source
        isRunning = true
        source.resume()
        return true
    }

    private func stopLocked() {
        let wasRunning = isRunning
        isRunning = false

        for (_, source) in clientSources {
            source.cancel()
        }
        clientSources.removeAll()
        clientBuffers.removeAll()

        listenSource?.cancel()
        listenSource = nil

        if wasRunning {
            Darwin.unlink(socketPath)
        }
    }

    private func acceptPendingClients(listenFD: Int32) {
        while true {
            let clientFD = Darwin.accept(listenFD, nil, nil)
            if clientFD < 0 {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    return
                }
                if errno == EINTR {
                    continue
                }
                NSLog("BarPilot StatusBus: accept() failed: \(String(cString: strerror(errno)))")
                return
            }

            guard setNonBlocking(clientFD) else {
                Darwin.close(clientFD)
                continue
            }

            var noSigPipe: Int32 = 1
            Darwin.setsockopt(clientFD, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            let source = DispatchSource.makeReadSource(fileDescriptor: clientFD, queue: queue)
            clientSources[clientFD] = source
            clientBuffers[clientFD] = Data()

            source.setEventHandler { [weak self] in
                self?.readFromClient(clientFD)
            }
            source.setCancelHandler { [weak self] in
                self?.clientBuffers.removeValue(forKey: clientFD)
                self?.clientSources.removeValue(forKey: clientFD)
                Darwin.close(clientFD)
            }
            source.resume()
        }
    }

    private func readFromClient(_ clientFD: Int32) {
        while true {
            let bytesRead = Darwin.read(clientFD, &readBuffer, readBuffer.count)
            if bytesRead > 0 {
                var pending = clientBuffers[clientFD] ?? Data()
                if pending.count + bytesRead > maxClientBufferBytes {
                    NSLog("BarPilot StatusBus: client message exceeded \(maxClientBufferBytes) bytes, dropping connection")
                    clientSources[clientFD]?.cancel()
                    return
                }
                pending.append(contentsOf: readBuffer[..<bytesRead])
                drainLines(from: &pending)
                clientBuffers[clientFD] = pending
            } else if bytesRead == 0 {
                if var pending = clientBuffers[clientFD], !pending.isEmpty {
                    processLine(pending)
                    pending.removeAll(keepingCapacity: false)
                    clientBuffers[clientFD] = pending
                }
                clientSources[clientFD]?.cancel()
                return
            } else {
                if errno == EAGAIN || errno == EWOULDBLOCK {
                    return
                }
                if errno == EINTR {
                    continue
                }
                clientSources[clientFD]?.cancel()
                return
            }
        }
    }

    private func drainLines(from buffer: inout Data) {
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let lineData = Data(buffer[..<newlineIndex])
            buffer.removeSubrange(...newlineIndex)
            processLine(lineData)
        }
    }

    private func processLine(_ data: Data) {
        guard let raw = String(data: data, encoding: .utf8) else {
            NSLog("BarPilot StatusBus: ignoring non-UTF8 payload")
            return
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        do {
            let payload = try decoder.decode(StatusBusPayload.self, from: Data(trimmed.utf8))
            store.apply(payload)
        } catch {
            NSLog("BarPilot StatusBus: ignoring malformed JSON: \(error)")
        }
    }

    private func setNonBlocking(_ fd: Int32) -> Bool {
        let flags = Darwin.fcntl(fd, F_GETFL, 0)
        guard flags >= 0 else { return false }
        return Darwin.fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0
    }

    deinit {
        stop()
    }
}
