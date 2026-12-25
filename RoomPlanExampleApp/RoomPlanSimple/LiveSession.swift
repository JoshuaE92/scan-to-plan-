/*
Scan-to-Plan addition.

Live workspace, the connection: nearby devices talk directly to each other (Apple's Multipeer Connectivity: same Wi-Fi, or
device to device), encrypted, without a server. The host has to accept each person before they get anything.

    host:   start(...)  -> others see it under Join
    guest:  look() -> join(...) -> the room arrives -> onRoom -> it opens -> photos follow

Everything here runs on the main thread; the system calls us on its own threads, so each call hops over first.
No UIKit, so the Mac self-test can connect two of these for real (tools/run_live_selftest.sh).
*/

import Foundation
import MultipeerConnectivity

final class LiveSession: NSObject {
    static let shared = LiveSession()
    static let service = "scan2plan"        // also in Info.plist (NSBonjourServices)

    enum Role { case none, host, guest }
    struct Person { var name: String; var pose: LivePose?; var seen = Date(); var isHost = false }
    struct Nearby: Equatable { let peer: MCPeerID; let title: String; var name: String { peer.displayName } }

    private(set) var role = Role.none
    private(set) var folder: String?                        // the room that's live, by its folder name on THIS device
    private(set) var people: [MCPeerID: Person] = [:]       // everyone else who's in
    private(set) var nearby: [Nearby] = []

    // Who's listening (one room at a time)
    var onPeople: (() -> Void)?                             // someone came or left
    var onTags: ((_ change: (([Tag]) -> [Tag])) -> Void)? { didSet { flush() } }
    var onAsk: ((_ name: String, _ answer: @escaping (Bool) -> Void) -> Void)?       // host: may this person in?
    var onNearby: (() -> Void)?
    var onRoom: ((_ folder: String) -> Void)?               // guest: the room is here
    var onEnd: ((_ why: String) -> Void)?
    var currentTags: (() -> [Tag])?                         // host

    private var me: MCPeerID?
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var hostPeer: MCPeerID?
    private var home: URL?                                  // host: what to send. guest: where photos go
    private var rooms: URL?
    private var package: (() throws -> Data)?
    private var waiting: [([Tag]) -> [Tag]] = []            // tag changes that came in before the room was open
    private var lastPose = Date.distantPast

    // MARK: - Host

    func start(folder: String, home: URL, title: String, name: String) {
        stop()
        role = .host
        self.folder = folder
        self.home = home
        package = { try RoomPackage.pack(home, name: folder, title: title) }
        open(name)
        let advertiser = MCNearbyServiceAdvertiser(peer: me!, discoveryInfo: ["title": String(title.prefix(80))], serviceType: Self.service)
        advertiser.delegate = self
        advertiser.startAdvertisingPeer()
        self.advertiser = advertiser
    }

    private func sendRoom(to peer: MCPeerID) {
        guard let session, let package else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("room-\(UUID().uuidString)")
                try package().write(to: file)
                session.sendResource(at: file, withName: "room", toPeer: peer) { error in
                    try? FileManager.default.removeItem(at: file)
                    if let error { print("⚠️ live: the room didn't arrive: \(error)") }
                }
            } catch { print("⚠️ live: couldn't pack the room: \(error)") }
        }
    }

    /// One after the other, so tags and positions still get through quickly
    private func sendPhotos(_ names: ArraySlice<String>, to peer: MCPeerID) {
        guard let session, let home, let name = names.first, session.connectedPeers.contains(peer) else { return }
        let url = home.appendingPathComponent(RoomPackage.photos).appendingPathComponent(name)
        session.sendResource(at: url, withName: name, toPeer: peer) { [weak self] _ in
            DispatchQueue.main.async { if self?.session === session { self?.sendPhotos(names.dropFirst(), to: peer) } }
        }
    }

    // MARK: - Guest

    func look(name: String, rooms: URL) {
        stop()
        self.rooms = rooms
        open(name)
        let browser = MCNearbyServiceBrowser(peer: me!, serviceType: Self.service)
        browser.delegate = self
        browser.startBrowsingForPeers()
        self.browser = browser
    }

    func join(_ host: Nearby) {
        guard let session, let browser else { return }
        role = .guest
        hostPeer = host.peer
        browser.invitePeer(host.peer, to: session, withContext: nil, timeout: 60)
    }

    /// The room is on screen: ask for the photos that aren't here yet, and the newest tags
    func opened() {
        guard role == .guest, let home else { return }
        let photos = (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(RoomPackage.photos).path)) ?? []
        send(.opened(photos: photos))
    }

    // MARK: - Both

    var isLive: Bool { role == .host || (role == .guest && folder != nil) }

    func isLive(in folder: String) -> Bool { isLive && self.folder == folder }

    func send(_ changes: TagChanges) { if !changes.isEmpty { send(.tags(changes)) } }

    /// About 10 times a second is plenty, and a lost one doesn't matter: the next is on its way
    func send(_ pose: LivePose) {
        guard isLive, !people.isEmpty, Date().timeIntervalSince(lastPose) > 0.1 else { return }
        lastPose = Date()
        send(.pose(pose))
    }

    func stop() {
        if role == .host { send(.ended) } else if role == .guest { send(.left) }
        advertiser?.stopAdvertisingPeer()
        browser?.stopBrowsingForPeers()
        let old = session
        old?.delegate = nil
        // A moment for "ended" to get out before the line is cut
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { old?.disconnect() }
        advertiser = nil; browser = nil; session = nil; me = nil; hostPeer = nil; package = nil; home = nil
        role = .none; folder = nil; people = [:]; nearby = []; waiting = []
        onPeople = nil; onTags = nil; onAsk = nil; onNearby = nil; onRoom = nil; onEnd = nil; currentTags = nil
    }

    private func open(_ name: String) {
        var short = name.isEmpty ? "Someone" : name
        while short.utf8.count > 60 { short.removeLast() }           // the system allows 63 bytes
        me = MCPeerID(displayName: short)
        session = MCSession(peer: me!, securityIdentity: nil, encryptionPreference: .required)
        session!.delegate = self
    }

    private func end(_ why: String) {
        let tell = onEnd
        stop()
        tell?(why)
    }

    /// Positions go straight to everyone. Everything else goes through the host, so there's one order.
    private func send(_ message: LiveMessage, to only: MCPeerID? = nil) {
        guard let session, let data = try? JSONEncoder().encode(message) else { return }
        var isPose = false, toAll = role == .host
        switch message {
        case .pose: isPose = true; toAll = true
        case .left: toAll = true
        default: break
        }
        let all = session.connectedPeers
        let peers = only.map { [$0] } ?? (toAll ? all : all.filter { $0 == hostPeer })
        guard !peers.isEmpty else { return }
        do { try session.send(data, toPeers: peers, with: isPose ? .unreliable : .reliable) }
        catch { print("⚠️ live: \(error)") }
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

    private func received(_ message: LiveMessage, from peer: MCPeerID) {
        switch message {
        case .pose(let pose):
            guard people[peer] != nil else { return }
            people[peer]?.pose = pose
            people[peer]?.seen = Date()
        case .tags(let changes):
            guard role == .host || peer == hostPeer else { return }
            change { changes.applied(to: $0) }
            if role == .host { send(.tags(changes)) }                // to everyone, also the sender: this is the order that counts
        case .allTags(let tags):
            guard role == .guest, peer == hostPeer else { return }
            change { _ in tags }
        case .opened(let have):
            guard role == .host, let home else { return }
            if let tags = currentTags?() { send(.allTags(tags), to: peer) }
            let photos = (try? FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent(RoomPackage.photos).path)) ?? []
            sendPhotos(photos.filter { RoomPackage.isPhoto($0) && !have.contains($0) }.sorted()[...], to: peer)
        case .left:
            guard peer != hostPeer else { return }
            people[peer] = nil
            onPeople?()
        case .ended:
            guard role == .guest, peer == hostPeer else { return }
            end("\(peer.displayName) ended the live session.")
        }
    }
}

// MARK: - What the system tells us

extension LiveSession: MCSessionDelegate {
    private func onMain(_ session: MCSession, _ work: @escaping () -> Void) {
        DispatchQueue.main.async { [weak self] in if self?.session === session { work() } }        // not from a session that's over
    }

    func session(_ session: MCSession, peer: MCPeerID, didChange state: MCSessionState) {
        onMain(session) { [self] in
            switch state {
            case .connected:
                people[peer] = Person(name: peer.displayName, isHost: peer == hostPeer)
                if role == .host { sendRoom(to: peer) }
                onPeople?()
            case .notConnected:
                people[peer] = nil
                if role == .guest, peer == hostPeer { end(folder == nil ? "\(peer.displayName) didn't let you in, or the connection failed." : "Lost the connection to \(peer.displayName).") }
                else { onPeople?() }
            default: break
            }
        }
    }

    func session(_ session: MCSession, didReceive data: Data, fromPeer peer: MCPeerID) {
        guard let message = try? JSONDecoder().decode(LiveMessage.self, from: data) else { return }
        onMain(session) { [self] in received(message, from: peer) }
    }

    func session(_ session: MCSession, didFinishReceivingResourceWithName name: String, fromPeer peer: MCPeerID, at url: URL?, withError error: Error?) {
        // The file is gone when this returns, so read it now
        guard let url, error == nil, let data = try? Data(contentsOf: url) else {
            if name == "room" { onMain(session) { [self] in end("The room didn't arrive. Try joining again.") } }
            return
        }
        onMain(session) { [self] in
            guard role == .guest, peer == hostPeer else { return }
            if name == "room", folder == nil, let rooms {
                do {
                    let saved = try RoomPackage.save(RoomPackage.unpack(data), in: rooms, from: peer.displayName)
                    folder = saved
                    home = rooms.appendingPathComponent(saved, isDirectory: true)
                    browser?.stopBrowsingForPeers()
                    onRoom?(saved)
                } catch { end(error.localizedDescription) }
            } else if RoomPackage.isPhoto(name), let home {
                try? data.write(to: home.appendingPathComponent(RoomPackage.photos).appendingPathComponent(name), options: .atomic)
            }
        }
    }

    func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
}

extension LiveSession: MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate {
    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peer: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        DispatchQueue.main.async { [self] in
            guard advertiser === self.advertiser, let session, let onAsk else { invitationHandler(false, nil); return }
            onAsk(peer.displayName) { [weak self] yes in invitationHandler(yes && self?.session === session, session) }
        }
    }

    func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didNotStartAdvertisingPeer error: Error) {
        DispatchQueue.main.async { [self] in if advertiser === self.advertiser { end("Couldn't start: \(error.localizedDescription) Check that Local Network is on for this app in Settings.") } }
    }

    func browser(_ browser: MCNearbyServiceBrowser, foundPeer peer: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        DispatchQueue.main.async { [self] in
            guard browser === self.browser else { return }
            nearby.removeAll { $0.peer == peer }
            nearby.append(Nearby(peer: peer, title: info?["title"] ?? "A room"))
            onNearby?()
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, lostPeer peer: MCPeerID) {
        DispatchQueue.main.async { [self] in
            guard browser === self.browser else { return }
            nearby.removeAll { $0.peer == peer }
            onNearby?()
        }
    }

    func browser(_ browser: MCNearbyServiceBrowser, didNotStartBrowsingForPeers error: Error) {
        DispatchQueue.main.async { [self] in if browser === self.browser { end("Couldn't look for rooms: \(error.localizedDescription) Check that Local Network is on for this app in Settings.") } }
    }
}
