/*
Scan-to-Plan addition.

Live workspace, the connection: nearby devices find each other and talk directly (Apple's Network framework: same Wi-Fi, or
device to device), without a server. The host has to accept each person before they get anything.

    host:   start(...)  -> others see it under Join
    guest:  look() -> join(...) -> the room arrives -> onRoom -> it opens -> photos follow

Every guest has one line, to the host. The host passes things on, so there's one order for everybody.

If the line breaks, the guest's device calls again by itself and is let in without asking (it proves it has the key it got the first
time). A guest keeps every change until the host has sent it back, so what was done just before or during the break isn't lost.
(First version used MultipeerConnectivity. Apple is phasing it out, and on Dec 24 it locked up inside itself and froze the app.)

Everything here runs on the main thread, and nothing here waits: sending just hands the data to the system.
No UIKit, so the Mac self-test can connect these for real (tools/tests/run_live_selftest.sh).
*/

import CryptoKit
import Foundation
import Network

final class LiveSession {
    static let shared = LiveSession()
    static let service = "_scan2plan._tcp"          // also in Info.plist (NSBonjourServices)
    static let hostId = "host"

    enum Role { case none, host, guest }
    struct Person { var name: String; var pose: LivePose?; var seen = Date(); var track = LiveTrack(); var mark = LiveMark() }
    struct Nearby: Equatable { let endpoint: NWEndpoint; let name: String; let title: String }

    private(set) var role = Role.none
    private(set) var folder: String?                        // the room that's live, by its folder name on THIS device
    private(set) var people: [String: Person] = [:]         // everyone else who's in, by id
    private(set) var nearby: [Nearby] = []

    // Who's listening (one room at a time)
    var onPeople: (() -> Void)?                             // someone came or left
    var onChange: ((_ change: LiveChange, _ by: String) -> Void)? { didSet { flush() } }
    var onAsk: ((_ name: String, _ code: String, _ answer: @escaping (Bool) -> Void) -> Void)?       // host: may this person in?
    /// Guest: the code to read out to the host. Both screens show the same one only if they really are on one line together
    var joinCode: String? { role == .guest && folder == nil ? hostLink?.code : nil }
    var onNearby: (() -> Void)?
    var onRoom: ((_ folder: String) -> Void)?               // guest: the room is here
    var onEnd: ((_ why: String) -> Void)?
    var currentPlan: (() -> LivePlan)?                      // host
    private(set) var colors: [String: Int] = [:]            // everyone's color, by name
    private(set) var myName = ""                            // how the others see you

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var links: [String: LiveLink] = [:]             // host: everyone who called, also before they're let in
    private var hostLink: LiveLink?                         // guest
    private var hostName = ""
    private var home: URL?                                  // host: what to send. guest: where photos go
    private var rooms: URL?
    private var package: (() throws -> Data)?
    private var waiting: [(LiveChange, String)] = []        // changes that came in before the room was open

    /// Guest: the line broke and we're calling again. The room stays open and you can go on working.
    private(set) var isReconnecting = false
    private struct Seat { var name: String; let key: Data; var got = 0 }
    private var seats: [String: Seat] = [:]                 // host: everyone who was let in, also while their line is down
    private var mySeat: (id: String, key: Data)?            // guest
    private var hostAt: NWEndpoint?
    private var isOpened = false
    private var unsent: [LiveChange] = []                   // guest: made while the line was down
    private var unconfirmed: [LiveChange] = []              // guest: sent, but not back from the host yet
    private var confirmed = 0
    private var hasRouteOut: Bool { (unconfirmed + unsent).contains { if case .route = $0 { return true }; return false } }
    private var myMark = LiveMark(), sentMark = LiveMark(), markTimer: Timer?
    private var lastPose = Date.distantPast
    private var round = 0                                   // goes up at every stop, so a late timer knows it's too late
    private var restarts = 0

    // MARK: - Host

    func start(folder: String, home: URL, title: String, name: String, colors: [String: Int] = [:]) {
        stop()
        role = .host
        self.folder = folder
        self.home = home
        myName = Self.clean(name)
        self.colors = colors
        Team.giveColor(to: myName, in: &self.colors)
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
        // Whoever calls and then says nothing would keep a place that someone else needs
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak link] in
            guard let self, let link, self.links[id] === link, !link.isTrusted, !link.hasAsked else { return }
            link.finish()
            self.links[id] = nil
        }
    }

    private func asked(_ id: String, name: String) {
        guard let link = links[id], !link.isTrusted, !link.hasAsked else { return }
        link.hasAsked = true
        // A moment later: a call that was stuck can come through just as the guest hangs up. Nobody should be asked about that one.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self, weak link] in
            if let self, let link, self.links[id] === link { self.ask(id, link, name: Self.clean(name)) }
        }
    }

    private func ask(_ id: String, _ link: LiveLink, name: String) {
        let answer: (Bool) -> Void = { [weak self, weak link] yes in
            guard let self, let link, self.links[id] === link else { return }        // gave up meanwhile
            guard yes else { link.send(.refused); link.finish(); self.links[id] = nil; return }
            link.isTrusted = true
            // Two people called Josh (or one Josh with two devices): the second is "Josh 2", or you couldn't tell who did what
            let taken = Set([self.myName.lowercased()] + self.people.values.map { $0.name.lowercased() })
            let name = taken.contains(name.lowercased()) ? (2...).lazy.map { "\(name) \($0)" }.first { !taken.contains($0.lowercased()) }! : name
            // Someone by this name whose line is down: this is most likely them, after restarting the app
            self.seats = self.seats.filter { $0.value.name.lowercased() != name.lowercased() }
            let seat = UUID().uuidString, key = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
            self.seats[seat] = Seat(name: name, key: key)
            link.seat = seat
            self.people[id] = Person(name: name)
            Team.giveColor(to: name, in: &self.colors)
            link.send(.you(name: name, seat: seat, key: key))
            self.tellWhoIsHere()
            self.sendRoom(on: link)
        }
        if let onAsk { onAsk(name, link.code ?? "", answer) } else { answer(false) }
    }

    /// Someone we let in before
    private func cameBack(_ id: String, seat: String, proof: Data) {
        guard let link = links[id], !link.isTrusted else { return }
        guard let known = seats[seat], link.isProof(proof, of: known.key) else { link.send(.refused); link.finish(); links[id] = nil; return }
        for (old, other) in links where other.seat == seat {        // we hadn't noticed yet that their old line is dead
            other.finish()
            links[old] = nil
            people[old] = nil
        }
        link.seat = seat
        link.isTrusted = true
        people[id] = Person(name: known.name)
        link.send(.back(seat: seat, proof: link.proof(of: known.key), got: known.got))
        tellWhoIsHere()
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
            link.send(.people(names, colors: colors))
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
        hostAt = host.endpoint
        call(1)
        giveUp(after: 25, unless: { $0.hostLink?.hasHeard == true || $0.folder != nil }, "Couldn't reach \(hostName). Are both devices on the same Wi-Fi?")
        giveUp(after: 75, unless: { $0.folder != nil }, "\(hostName) didn't answer.")
    }

    /// The first call. Now and then a line opens but what we say stays stuck on the way (seen on the Mac, Dec 25): then we hang up and
    /// call again. Only as long as the host never said a word, so nobody is asked twice.
    private func call(_ attempt: Int) {
        guard let hostAt else { return }
        let link = LiveLink(NWConnection(to: hostAt, using: LiveLink.parameters), isHost: false)
        hostLink = link
        let next: () -> Void = { [weak self, weak link, round] in
            guard let self, let link, self.round == round, self.hostLink === link else { return }
            guard !link.hasHeard, attempt < 5 else { self.end("The connection to \(self.hostName) failed."); return }
            link.finish()
            self.call(attempt + 1)
        }
        link.onMessage = { [weak self] in self?.received($0, from: Self.hostId) }
        link.onFile = { [weak self] in self?.received(file: $0, $1) }
        link.onClose = { [weak self] in if self?.folder == nil { next() } else { self?.lineBroke() } }
        link.onOpen = { [weak self] in self?.onNearby?() }  // the code can be shown now
        link.send(.hello(name: myName))
        link.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak link] in if link?.isOpen == false { next() } }
    }

    private func lineBroke() {
        hostLink = nil
        isReconnecting = true
        people = [:]
        onPeople?()
        callAgain(1)
    }

    /// Counted in tries, not minutes: while the app is in the background nothing runs, and it should still try when you're back.
    private func callAgain(_ attempt: Int) {
        guard isReconnecting, let hostAt, let mySeat else { return }
        guard attempt <= 40 else { end("Lost the connection to \(hostName)."); return }
        let link = LiveLink(NWConnection(to: hostAt, using: LiveLink.parameters), isHost: false)
        hostLink = link
        let next: () -> Void = { [weak self, weak link, round] in
            guard let self, let link, self.round == round, self.isReconnecting, self.hostLink === link else { return }
            link.finish()
            self.hostLink = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in if let self, self.round == round { self.callAgain(attempt + 1) } }
        }
        link.onOpen = { [weak link] in if let link { link.send(.back(seat: mySeat.id, proof: link.proof(of: mySeat.key), got: 0)) } }
        link.onMessage = { [weak self, weak link] message in
            guard let self, let link, self.hostLink === link else { return }
            switch message {
            case .back(_, let proof, let got) where link.isProof(proof, of: mySeat.key): self.weAreBack(on: link, got: got)
            case .refused: self.end("The live session with \(self.hostName) is over, or someone else joined with your name. You can join again from My rooms.")
            default: break                                  // not proven to be our host: nothing it says counts
            }
        }
        link.onClose = next
        link.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: next)
    }

    private func weAreBack(on link: LiveLink, got: Int) {
        isReconnecting = false
        link.onMessage = { [weak self] in self?.received($0, from: Self.hostId) }
        link.onFile = { [weak self] in self?.received(file: $0, $1) }
        link.onClose = { [weak self] in self?.lineBroke() }
        // What the host doesn't have yet, in order. Of the routes only the last one matters.
        let missing = Array(unconfirmed.dropFirst(max(0, got - confirmed))) + unsent
        confirmed = got
        unconfirmed = Self.withLastRoute(missing)
        unsent = []
        for change in unconfirmed { link.send(.change(by: "", change)) }
        link.send(.mark(from: "", myMark))
        if isOpened { opened() }                            // after our changes, so the plan we get back has them in it
    }

    private static func withLastRoute(_ changes: [LiveChange]) -> [LiveChange] {
        func isRoute(_ change: LiveChange) -> Bool { if case .route = change { return true }; return false }
        let last = changes.lastIndex(where: isRoute)
        return changes.enumerated().filter { !isRoute($0.element) || $0.offset == last }.map(\.element)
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
        isOpened = true
        guard !isReconnecting else { return }                // goes out when we're back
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

    func send(_ change: LiveChange) {
        guard isLive else { return }
        if role == .host { sendAll(.change(by: myName, change)); return }
        if isReconnecting { unsent = Self.withLastRoute(unsent + [change]); return }
        unconfirmed.append(change)
        hostLink?.send(.change(by: "", change))
    }

    /// What you're busy with. At most 10 times a second, and the last one always goes out.
    func send(_ mark: LiveMark) {
        myMark = mark
        guard isLive, !isReconnecting, markTimer == nil, mark != sentMark else { return }
        sentMark = mark
        if role == .host { pass(mark, from: Self.hostId) } else { hostLink?.send(.mark(from: "", mark)) }
        markTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.markTimer = nil
            self.send(self.myMark)
        }
    }

    private func pass(_ mark: LiveMark, from id: String) {
        for (other, link) in links where other != id && link.isTrusted { link.send(.mark(from: id, mark)) }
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

    /// `why`: what the guests read when the host stops
    func stop(why: String? = nil) {
        round += 1
        markTimer?.invalidate()
        markTimer = nil; myMark = LiveMark(); sentMark = LiveMark(); colors = [:]
        isReconnecting = false; seats = [:]; mySeat = nil; hostAt = nil; isOpened = false; unsent = []; unconfirmed = []; confirmed = 0
        listener?.cancel()
        browser?.cancel()
        // Say goodbye, then hang up. Whoever isn't in yet is just told no.
        for link in links.values { link.send(link.isTrusted ? .ended(why: why) : .refused); link.finish() }
        if let hostLink { hostLink.send(.left); hostLink.finish() }
        listener = nil; browser = nil; links = [:]; hostLink = nil; hostName = ""; package = nil; home = nil; rooms = nil
        role = .none; folder = nil; people = [:]; nearby = []; waiting = []; restarts = 0
        onPeople = nil; onChange = nil; onAsk = nil; onNearby = nil; onRoom = nil; onEnd = nil; currentPlan = nil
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
        guard let onChange else { return }
        let changes = waiting
        waiting = []
        for (change, by) in changes { onChange(change, by) }
    }

    private func take(_ change: LiveChange, by who: String) {
        if let onChange { onChange(change, who) } else { waiting.append((change, who)) }
    }

    private func received(_ message: LiveMessage, from id: String) {
        if role == .host {
            guard let link = links[id] else { return }
            if case .hello(let name) = message { asked(id, name: name); return }
            if case .back(let seat, let proof, _) = message { cameBack(id, seat: seat, proof: proof); return }
            guard link.isTrusted else { return }                    // not let in yet: nothing else counts
            switch message {
            case .pose(_, let pose):
                seen(id, pose)
                pass(pose, from: id)
            case .mark(_, let mark):
                people[id]?.mark = mark
                pass(mark, from: id)
            case .change(_, let change):
                if let seat = link.seat { seats[seat]?.got += 1 }
                if case .plan = change { return }                   // only the host hands out whole plans
                let who = people[id]?.name ?? "Someone"
                let change = change.signed(by: who, over: currentPlan?())      // nobody signs as someone else
                take(change, by: who)
                sendAll(.change(by: who, change))                   // to everyone, also the sender: this is the order that counts
            case .opened(let have):
                if let plan = currentPlan?() { link.send(.change(by: myName, .plan(plan))) }
                link.send(.mark(from: Self.hostId, myMark))
                for (other, person) in people where other != id { link.send(.mark(from: other, person.mark)) }
                guard let home else { return }
                let photos = (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(RoomPackage.photos).path)) ?? []
                sendPhotos(photos.filter { RoomPackage.isPhoto($0) && !have.contains($0) }.sorted()[...], on: link)
            case .left:
                if let seat = link.seat { seats[seat] = nil }
                link.finish()
                lost(id)
            default: break
            }
        } else if role == .guest {
            switch message {
            case .you(let name, let seat, let key):
                myName = Self.clean(name)
                mySeat = (seat, key)
            case .people(let names, let colors):
                self.colors = colors
                people = Dictionary(uniqueKeysWithValues: names.map { id, name in
                    var person = people[id] ?? Person(name: "")
                    person.name = Self.clean(name)
                    return (id, person)
                })
                onPeople?()
            case .pose(let who, let pose): seen(who, pose)
            case .mark(let who, let mark): people[who]?.mark = mark
            case .change(let who, let change):
                // Our own route is already on our screen. And until it comes back from the host, any other route is older than ours:
                // showing it would make the line jump back under the finger.
                var change = change
                if case .plan(var plan) = change {
                    if hasRouteOut { plan.route = nil; change = .plan(plan) }
                } else if who == myName, !unconfirmed.isEmpty {
                    unconfirmed.removeFirst()                       // the host has it
                    confirmed += 1
                    if case .route = change { return }
                } else if case .route = change, hasRouteOut { return }
                take(change, by: who)
            case .refused: end("\(hostName) didn't let you in.")
            case .ended(let why): end(why ?? "\(hostName) ended the live session.")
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

#if LIVE_TEST
extension LiveSession {
    var line: LiveLink? { hostLink }
    var nearbyHost: NWEndpoint? { hostAt }
    var seatId: String? { mySeat?.id }
}
#endif

/// One line between two devices. Each side makes a fresh key when it connects (X25519), and everything after that is encrypted
/// (ChaCha20-Poly1305, a different key each way, numbered so nothing can be repeated or left out). On the line: length, then data.
final class LiveLink {
    var onMessage: ((LiveMessage) -> Void)?
    var onFile: ((_ name: String, _ data: Data) -> Void)?
    var onClose: (() -> Void)?                          // the other side is gone. Not when we hang up ourselves
    var isTrusted = false                               // host: let in
    var hasAsked = false
    var seat: String?                                   // host: whose line this is
    var onOpen: (() -> Void)?                           // the keys are there
    private(set) var isClosed = false
    var isOpen: Bool { sendKey != nil }

    private let connection: NWConnection
    private let isHost: Bool
    private let secret = Curve25519.KeyAgreement.PrivateKey()
    private var sendKey: SymmetricKey?, readKey: SymmetricKey?
    private var sent: UInt64 = 0, read: UInt64 = 0
    private var early: [(Data, (() -> Void)?)] = []     // written before the keys were there
    private var inFlight = 0
    private var shaken = Data()                         // both public keys: different for every connection
    private(set) var hasHeard = false                   // they said something after the keys
    private var heard = 0.0, ticked = 0.0, heartbeat: Timer?
    #if LIVE_TEST
    var isMuted = false                                 // self-test: Wi-Fi gone, nobody told
    func cut() { close() }
    #endif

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

    /// Says something every 2 seconds. Nothing from the other side for 7 seconds = the line is dead
    /// (sooner if they never said anything at all). (The system can take minutes to notice
    /// when we're sending, and it doesn't always tell.)
    private func startHeartbeat() {
        heard = ProcessInfo.processInfo.systemUptime
        ticked = heard
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if now - self.ticked > 4 { self.heard = now }           // it was us who were busy or asleep: listen first
            self.ticked = now
            if now - self.heard > (self.hasHeard ? 7 : 3.5) { self.close() } else { self.send(Data([2]), then: nil) }
        }
        RunLoop.main.add(timer, forMode: .common)               // also while someone is scrolling
        heartbeat = timer
    }

    /// Proof that we have this key, only good on this connection: someone who overhears or passes it on can't use it elsewhere
    func proof(of key: Data) -> Data { Data(HMAC<SHA256>.authenticationCode(for: words(fromHost: isHost), using: SymmetricKey(data: key))) }
    func isProof(_ proof: Data, of key: Data) -> Bool {
        !shaken.isEmpty && HMAC<SHA256>.isValidAuthenticationCode(proof, authenticating: words(fromHost: !isHost), using: SymmetricKey(data: key))
    }
    private func words(fromHost: Bool) -> Data { Data((fromHost ? "host" : "guest").utf8) + shaken }

    /// Six digits made from both keys of this one connection, the same on both screens. Someone in between has other keys, so another code
    var code: String? {
        guard !shaken.isEmpty else { return nil }
        let number = SHA256.hash(data: Data("code".utf8) + shaken).prefix(4).reduce(0) { $0 << 8 | Int($1) } % 1_000_000
        return String(format: "%03d %03d", number / 1000, number % 1000)
    }

    /// Hangs up after what was sent has gone out
    func finish() {
        guard !isClosed else { return }
        isClosed = true
        heartbeat?.invalidate()
        onMessage = nil; onFile = nil; onClose = nil; onOpen = nil
        let connection = connection
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in })
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { connection.cancel() }
    }

    private func close() {
        guard !isClosed else { return }
        isClosed = true
        heartbeat?.invalidate()
        connection.cancel()
        let tell = onClose
        onMessage = nil; onFile = nil; onClose = nil; onOpen = nil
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
        #if LIVE_TEST
        if isMuted { return }
        #endif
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
            // Someone who isn't let in can only send a few words. A guest sends changes, only the host sends whole rooms
            guard length > 0, length <= (!self.isHost ? 100_000_000 : self.isTrusted ? 5_000_000 : 2_000) else { self.close(); return }
            self.readRest(length, Data())
        }
    }

    /// Piece by piece, so a big photo on slow Wi-Fi also counts as hearing something
    private func readRest(_ length: Int, _ soFar: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: length - soFar.count) { [weak self] piece, _, _, error in
            guard let self, !self.isClosed else { return }
            #if LIVE_TEST
            if self.isMuted { return }
            #endif
            guard error == nil, let piece, !piece.isEmpty else { self.close(); return }
            self.heard = ProcessInfo.processInfo.systemUptime
            let body = soFar + piece
            if body.count < length { self.readRest(length, body); return }
            guard self.take(body) else { self.close(); return }
            self.readNext()
        }
    }

    private func take(_ data: Data) -> Bool {
        guard let readKey else { return agree(on: data) }
        guard data.count > 16, let nonce = try? Self.nonce(read),
              let box = try? ChaChaPoly.SealedBox(nonce: nonce, ciphertext: data.dropLast(16), tag: data.suffix(16)),
              let plain = try? ChaChaPoly.open(box, using: readKey), let kind = plain.first else { return false }
        read += 1
        hasHeard = true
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
        shaken = salt
        sendKey = key(isHost ? "host to guest" : "guest to host")
        readKey = key(isHost ? "guest to host" : "host to guest")
        let held = early
        early = []
        held.forEach { send($0.0, then: $0.1) }
        startHeartbeat()
        onOpen?()
        return true
    }

    private static func nonce(_ number: UInt64) throws -> ChaChaPoly.Nonce {
        try ChaChaPoly.Nonce(data: Data(count: 4) + withUnsafeBytes(of: number.littleEndian) { Data($0) })
    }
}
