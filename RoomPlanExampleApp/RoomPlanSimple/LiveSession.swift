/*
Scan-to-Plan addition.

Live workspace, the connection: nearby devices find each other and talk directly (Apple's Network framework: same Wi-Fi, or
device to device), without a server. The host has to accept each person before they get anything.

    host:   start(...)  -> others see it under Join
    guest:  look() -> join(...) -> the room arrives -> onRoom -> it opens -> photos follow

Every guest has one line, to the host. The host passes things on, so there's one order for everybody.
(First version used MultipeerConnectivity. Apple is phasing it out, and on Dec 24 it locked up inside itself and froze the app.)

Everything here runs on the main thread, and nothing here waits: sending just hands the data to the system.
No UIKit, so the Mac self-test can connect these for real (tools/run_live_selftest.sh).
*/

import CryptoKit
import Foundation
import Network

final class LiveSession {
    static let shared = LiveSession()
    static let service = "_scan2plan._tcp"          // also in Info.plist (NSBonjourServices)
    static let hostId = "host"

    enum Role { case none, host, guest }
    struct Person { var name: String; var pose: LivePose?; var seen = Date(); var track = LiveTrack() }
    struct Nearby: Equatable { let endpoint: NWEndpoint; let name: String; let title: String }

    private(set) var role = Role.none
    private(set) var folder: String?                        // the room that's live, by its folder name on THIS device
    private(set) var people: [String: Person] = [:]         // everyone else who's in, by id
    private(set) var nearby: [Nearby] = []

    // Who's listening (one room at a time)
    var onPeople: (() -> Void)?                             // someone came or left
    var onTags: ((_ change: (([Tag]) -> [Tag])) -> Void)? { didSet { flush() } }
    var onAsk: ((_ name: String, _ answer: @escaping (Bool) -> Void) -> Void)?       // host: may this person in?
    var onNearby: (() -> Void)?
    var onRoom: ((_ folder: String) -> Void)?               // guest: the room is here
    var onEnd: ((_ why: String) -> Void)?
    var currentTags: (() -> [Tag])?                         // host

    private var myName = ""
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var links: [String: LiveLink] = [:]             // host: everyone who called, also before they're let in
    private var hostLink: LiveLink?                         // guest
    private var hostName = ""
    private var home: URL?                                  // host: what to send. guest: where photos go
    private var rooms: URL?
    private var package: (() throws -> Data)?
    private var waiting: [([Tag]) -> [Tag]] = []            // tag changes that came in before the room was open
    private var lastPose = Date.distantPast
    private var round = 0                                   // goes up at every stop, so a late timer knows it's too late
    private var restarts = 0

    // MARK: - Host

    func start(folder: String, home: URL, title: String, name: String) {
        stop()
        role = .host
        self.folder = folder
        self.home = home
        myName = Self.clean(name)
        package = { try RoomPackage.pack(home, name: folder, title: title) }
        listen(title: title)
    }

    private func listen(title: String) {
        guard let listener = try? NWListener(using: LiveLink.parameters) else { end("Couldn't start. Check that Wi-Fi is on."); return }
        self.listener = listener
        listener.service = .init(name: myName, type: Self.service, txtRecord: NWTXTRecord(["name": myName, "title": String(title.prefix(60))]))
        listener.newConnectionHandler = { [weak self] in self?.called($0) }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            guard let self, let listener, self.listener === listener else { return }
            switch state {
            case .ready: self.restarts = 0
            // Happens when the app comes back from the background. Whoever is in stays in.
            case .failed(let error):
                listener.cancel()
                self.again(error, "Couldn't start: ") { $0.listen(title: title) }
            default: break
            }
        }
        listener.start(queue: .main)
    }

    private func called(_ connection: NWConnection) {
        guard role == .host, links.count < 12 else { connection.cancel(); return }
        let id = UUID().uuidString, link = LiveLink(connection, isHost: true)
        links[id] = link
        link.onMessage = { [weak self] in self?.received($0, from: id) }
        link.onClose = { [weak self] in self?.lost(id) }
        link.start()
    }

    private func asked(_ id: String, name: String) {
        guard let link = links[id], !link.isTrusted, !link.hasAsked else { return }
        link.hasAsked = true
        let name = Self.clean(name)
        let answer: (Bool) -> Void = { [weak self, weak link] yes in
            guard let self, let link, self.links[id] === link else { return }        // gave up meanwhile
            guard yes else { link.send(.refused); link.finish(); self.links[id] = nil; return }
            link.isTrusted = true
            self.people[id] = Person(name: name)
            self.tellWhoIsHere()
            self.sendRoom(on: link)
        }
        if let onAsk { onAsk(name, answer) } else { answer(false) }
    }

    private func sendRoom(on link: LiveLink) {
        guard let package else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak link] in
            let packed = Result { try package() }
            DispatchQueue.main.async {
                switch packed {
                case .success(let data): link?.send(file: "room", data)
                case .failure(let error): print("⚠️ live: couldn't pack the room: \(error)"); link?.finish()
                }
            }
        }
    }

    /// One after the other, so tags and positions still get through quickly
    private func sendPhotos(_ names: ArraySlice<String>, on link: LiveLink) {
        guard let home, let name = names.first, !link.isClosed else { return }
        guard let data = try? Data(contentsOf: home.appendingPathComponent(RoomPackage.photos).appendingPathComponent(name)) else { sendPhotos(names.dropFirst(), on: link); return }
        link.send(file: name, data) { [weak self, weak link] in if let link { self?.sendPhotos(names.dropFirst(), on: link) } }
    }

    private func lost(_ id: String) {
        links[id] = nil
        guard people.removeValue(forKey: id) != nil else { return }
        tellWhoIsHere()
    }

    /// Everyone gets the whole list, without themselves
    private func tellWhoIsHere() {
        for (id, link) in links where link.isTrusted {
            var names = people.mapValues(\.name)
            names[id] = nil
            names[Self.hostId] = myName
            link.send(.people(names))
        }
        onPeople?()
    }

    // MARK: - Guest

    func look(name: String, rooms: URL) {
        stop()
        self.rooms = rooms
        myName = Self.clean(name)
        browse()
    }

    private func browse() {
        let parameters = NWParameters()
        parameters.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: Self.service, domain: nil), using: parameters)
        self.browser = browser
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            guard let self, let browser, self.browser === browser else { return }
            self.nearby = results.compactMap { result in
                guard case .bonjour(let about) = result.metadata else { return nil }
                return Nearby(endpoint: result.endpoint, name: Self.clean(about["name"] ?? ""), title: String((about["title"] ?? "A room").prefix(60)))
            }.sorted { ($0.name, $0.title) < ($1.name, $1.title) }
            self.onNearby?()
        }
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            guard let self, let browser, self.browser === browser else { return }
            switch state {
            case .ready: self.restarts = 0
            case .failed(let error):
                browser.cancel()
                self.again(error, "Couldn't look for rooms: ") { $0.browse() }
            case .waiting(let error) where Self.isDenied(error): self.end(Self.denied)
            default: break
            }
        }
        browser.start(queue: .main)
    }

    func join(_ host: Nearby) {
        guard role == .none, browser != nil else { return }
        role = .guest
        hostName = host.name
        let link = LiveLink(NWConnection(to: host.endpoint, using: LiveLink.parameters), isHost: false)
        hostLink = link
        link.onMessage = { [weak self] in self?.received($0, from: Self.hostId) }
        link.onFile = { [weak self] in self?.received(file: $0, $1) }
        link.onClose = { [weak self] in
            guard let self else { return }
            self.end(self.folder == nil ? "The connection to \(self.hostName) failed." : "Lost the connection to \(self.hostName).")
        }
        link.send(.hello(name: myName))
        link.start()
        giveUp(after: 15, unless: { $0.hostLink?.isOpen == true }, "Couldn't reach \(hostName). Are both devices on the same Wi-Fi?")
        giveUp(after: 75, unless: { $0.folder != nil }, "\(hostName) didn't answer.")
    }

    private func giveUp(after seconds: Double, unless done: @escaping (LiveSession) -> Bool, _ why: String) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self, round] in
            guard let self, self.round == round, !done(self) else { return }
            self.end(why)
        }
    }

    /// The room is on screen: ask for the photos that aren't here yet, and the newest tags
    func opened() {
        guard role == .guest, let home else { return }
        let photos = (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(RoomPackage.photos).path)) ?? []
        hostLink?.send(.opened(photos: photos))
    }

    private func received(file name: String, _ data: Data) {
        if name == "room", folder == nil, let rooms {
            do {
                let saved = try RoomPackage.save(RoomPackage.unpack(data), in: rooms, from: hostName)
                folder = saved
                home = rooms.appendingPathComponent(saved, isDirectory: true)
                browser?.cancel()
                browser = nil
                onRoom?(saved)
            } catch { end(error.localizedDescription) }
        } else if RoomPackage.isPhoto(name), let home {
            try? data.write(to: home.appendingPathComponent(RoomPackage.photos).appendingPathComponent(name), options: .atomic)
        }
    }

    // MARK: - Both

    var isLive: Bool { role == .host || (role == .guest && folder != nil) }

    func isLive(in folder: String) -> Bool { isLive && self.folder == folder }

    func send(_ changes: TagChanges) {
        guard !changes.isEmpty else { return }
        if role == .host { sendAll(.tags(changes)) } else { hostLink?.send(.tags(changes)) }
    }

    /// About 20 times a second is plenty, LiveTrack fills in the rest
    func send(_ pose: LivePose) {
        guard isLive, !people.isEmpty, Date().timeIntervalSince(lastPose) > 0.045 else { return }
        lastPose = Date()
        if role == .host { pass(pose, from: Self.hostId) } else { hostLink?.sendIfFree(.pose(from: "", pose)) }
    }

    private func pass(_ pose: LivePose, from id: String) {
        for (other, link) in links where other != id && link.isTrusted { link.sendIfFree(.pose(from: id, pose)) }
    }

    private func sendAll(_ message: LiveMessage) { for link in links.values where link.isTrusted { link.send(message) } }

    func stop() {
        round += 1
        listener?.cancel()
        browser?.cancel()
        // Say goodbye, then hang up. Whoever isn't in yet is just told no.
        for link in links.values { link.send(link.isTrusted ? .ended : .refused); link.finish() }
        if let hostLink { hostLink.send(.left); hostLink.finish() }
        listener = nil; browser = nil; links = [:]; hostLink = nil; hostName = ""; package = nil; home = nil; rooms = nil
        role = .none; folder = nil; people = [:]; nearby = []; waiting = []; restarts = 0
        onPeople = nil; onTags = nil; onAsk = nil; onNearby = nil; onRoom = nil; onEnd = nil; currentTags = nil
    }

    private func end(_ why: String) {
        let tell = onEnd
        stop()
        tell?(why)
    }

    /// Listening or looking broke off. Usually it works right away the second time.
    private func again(_ error: NWError, _ what: String, _ start: @escaping (LiveSession) -> Void) {
        if Self.isDenied(error) { end(Self.denied); return }
        restarts += 1
        guard restarts <= 5 else { end(what + error.localizedDescription); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self, round] in
            guard let self, self.round == round else { return }
            start(self)
        }
    }

    private static let denied = "This app isn't allowed to find nearby devices. Turn on Local Network for it in Settings, under Privacy."
    private static func isDenied(_ error: NWError) -> Bool { if case .dns(let code) = error { return code == -65570 }; return false }      // kDNSServiceErr_PolicyDenied

    private static func clean(_ name: String) -> String {
        let short = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(24))
        return short.isEmpty || short.utf8.count > 60 ? "Someone" : short          // Bonjour allows 63 bytes
    }

    private func flush() {
        guard let onTags else { return }
        let changes = waiting
        waiting = []
        changes.forEach(onTags)
    }

    private func change(_ how: @escaping ([Tag]) -> [Tag]) {
        if let onTags { onTags(how) } else { waiting.append(how) }
    }

    private func received(_ message: LiveMessage, from id: String) {
        if role == .host {
            guard let link = links[id] else { return }
            if case .hello(let name) = message { asked(id, name: name); return }
            guard link.isTrusted else { return }                    // not let in yet: nothing else counts
            switch message {
            case .pose(_, let pose):
                seen(id, pose)
                pass(pose, from: id)
            case .tags(let changes):
                change { changes.applied(to: $0) }
                sendAll(.tags(changes))                             // to everyone, also the sender: this is the order that counts
            case .opened(let have):
                if let tags = currentTags?() { link.send(.allTags(tags)) }
                guard let home else { return }
                let photos = (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(RoomPackage.photos).path)) ?? []
                sendPhotos(photos.filter { RoomPackage.isPhoto($0) && !have.contains($0) }.sorted()[...], on: link)
            case .left:
                link.finish()
                lost(id)
            default: break
            }
        } else if role == .guest {
            switch message {
            case .people(let names):
                people = Dictionary(uniqueKeysWithValues: names.map { id, name in (id, Person(name: Self.clean(name), pose: people[id]?.pose, seen: people[id]?.seen ?? Date())) })
                onPeople?()
            case .pose(let who, let pose): seen(who, pose)
            case .tags(let changes): change { changes.applied(to: $0) }
            case .allTags(let tags): change { _ in tags }
            case .refused: end("\(hostName) didn't let you in.")
            case .ended: end("\(hostName) ended the live session.")
            default: break
            }
        }
    }

    private func seen(_ id: String, _ pose: LivePose) {
        guard people[id] != nil else { return }
        people[id]?.pose = pose
        people[id]?.track.add(pose, now: ProcessInfo.processInfo.systemUptime)
        people[id]?.seen = Date()
    }
}

/// One line between two devices. Each side makes a fresh key when it connects (X25519), and everything after that is encrypted
/// (ChaCha20-Poly1305, a different key each way, numbered so nothing can be repeated or left out). On the line: length, then data.
final class LiveLink {
    var onMessage: ((LiveMessage) -> Void)?
    var onFile: ((_ name: String, _ data: Data) -> Void)?
    var onClose: (() -> Void)?                          // the other side is gone. Not when we hang up ourselves
    var isTrusted = false                               // host: let in
    var hasAsked = false
    private(set) var isClosed = false
    var isOpen: Bool { sendKey != nil }

    private let connection: NWConnection
    private let isHost: Bool
    private let secret = Curve25519.KeyAgreement.PrivateKey()
    private var sendKey: SymmetricKey?, readKey: SymmetricKey?
    private var sent: UInt64 = 0, read: UInt64 = 0
    private var early: [(Data, (() -> Void)?)] = []     // written before the keys were there
    private var inFlight = 0

    static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true                              // small messages right away
        tcp.enableKeepalive = true                      // notices a dead line in about 10 seconds
        tcp.keepaliveIdle = 4
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = true
        return parameters
    }

    init(_ connection: NWConnection, isHost: Bool) {
        self.connection = connection
        self.isHost = isHost
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in if case .failed = state { self?.close() } }
        connection.start(queue: .main)
        write(secret.publicKey.rawRepresentation, then: nil)
        readNext()
    }

    /// Hangs up after what was sent has gone out
    func finish() {
        guard !isClosed else { return }
        isClosed = true
        onMessage = nil; onFile = nil; onClose = nil
        let connection = connection
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { connection.cancel() }
    }

    private func close() {
        guard !isClosed else { return }
        isClosed = true
        connection.cancel()
        let tell = onClose
        onMessage = nil; onFile = nil; onClose = nil
        tell?()
    }

    // MARK: Sending

    func send(_ message: LiveMessage) {
        guard let data = try? JSONEncoder().encode(message) else { return }
        send(Data([0]) + data, then: nil)
    }

    /// For positions: if the line is busy, skip it. The next one is on its way and better.
    func sendIfFree(_ message: LiveMessage) { if isOpen, inFlight < 4 { send(message) } }

    func send(file name: String, _ data: Data, then: (() -> Void)? = nil) {
        let label = Data(name.utf8.prefix(255))
        send(Data([1, UInt8(label.count)]) + label + data, then: then)
    }

    private func send(_ plain: Data, then: (() -> Void)?) {
        guard !isClosed else { return }
        guard let sendKey else { early.append((plain, then)); return }
        guard let box = try? ChaChaPoly.seal(plain, using: sendKey, nonce: Self.nonce(sent)) else { return }
        sent += 1
        write(box.ciphertext + box.tag, then: then)
    }

    private func write(_ data: Data, then: (() -> Void)?) {
        var length = UInt32(data.count).bigEndian
        inFlight += 1
        connection.send(content: Data(bytes: &length, count: 4) + data, completion: .contentProcessed { [weak self] error in
            self?.inFlight -= 1
            if error == nil { then?() }
        })
    }

    // MARK: Receiving

    private func readNext() {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] head, _, _, error in
            guard let self, !self.isClosed else { return }
            guard error == nil, let head, head.count == 4 else { self.close(); return }
            let length = head.reduce(0) { $0 << 8 | Int($1) }
            // Someone who isn't let in can only send a few words
            guard length > 0, length <= (self.isHost && !self.isTrusted ? 2_000 : 100_000_000) else { self.close(); return }
            self.connection.receive(minimumIncompleteLength: length, maximumLength: length) { [weak self] body, _, _, error in
                guard let self, !self.isClosed else { return }
                guard error == nil, let body, body.count == length, self.take(body) else { self.close(); return }
                self.readNext()
            }
        }
    }

    private func take(_ data: Data) -> Bool {
        guard let readKey else { return agree(on: data) }
        guard data.count > 16, let nonce = try? Self.nonce(read),
              let box = try? ChaChaPoly.SealedBox(nonce: nonce, ciphertext: data.dropLast(16), tag: data.suffix(16)),
              let plain = try? ChaChaPoly.open(box, using: readKey), let kind = plain.first else { return false }
        read += 1
        let rest = Data(plain.dropFirst())
        if kind == 0 {
            if let message = try? JSONDecoder().decode(LiveMessage.self, from: rest) { onMessage?(message) }       // unknown = a newer app: skip it
        } else if kind == 1, let size = rest.first, rest.count > Int(size) {
            onFile?(String(decoding: rest.dropFirst().prefix(Int(size)), as: UTF8.self), Data(rest.dropFirst(1 + Int(size))))
        }
        return true
    }

    /// The first thing each side sends is its public key. Both can now work out the same two keys, and someone listening in can't.
    private func agree(on data: Data) -> Bool {
        guard let theirs = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: data),
              let shared = try? secret.sharedSecretFromKeyAgreement(with: theirs) else { return false }
        let mine = secret.publicKey.rawRepresentation
        let salt = isHost ? mine + data : data + mine
        func key(_ way: String) -> SymmetricKey { shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data(way.utf8), outputByteCount: 32) }
        sendKey = key(isHost ? "host to guest" : "guest to host")
        readKey = key(isHost ? "guest to host" : "host to guest")
        let held = early
        early = []
        held.forEach { send($0.0, then: $0.1) }
        return true
    }

    private static func nonce(_ number: UInt64) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(count: 4) + withUnsafeBytes(of: number.littleEndian) { Data($0) })
    }
}
