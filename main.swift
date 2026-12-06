import AppKit
import CryptoKit
import Network
import AVFoundation
import CoreAudio
import ShazamKit

let support = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/shazam-spotify")
let tokenFile = support.appendingPathComponent("token.json")
let redirect = "http://127.0.0.1:8898/callback"
var playlistName = "shazam"

func log(_ s: String) { FileHandle.standardError.write((s + "\n").data(using: .utf8)!) }

struct Tok: Codable { var client_id: String; var refresh_token: String; var access_token: String?; var expires: Double? }
func loadTok() -> Tok? { (try? Data(contentsOf: tokenFile)).flatMap { try? JSONDecoder().decode(Tok.self, from: $0) } }
func saveTok(_ t: Tok) {
    try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    try? JSONEncoder().encode(t).write(to: tokenFile)
    chmod(tokenFile.path, 0o600)
}

func form(_ d: [String: String]) -> Data {
    d.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)" }
        .joined(separator: "&").data(using: .utf8)!
}
func tokenRequest(_ body: [String: String]) -> [String: Any]? {
    var r = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
    r.httpMethod = "POST"; r.httpBody = form(body)
    r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
    let sem = DispatchSemaphore(value: 0); var out: [String: Any]?
    URLSession.shared.dataTask(with: r) { d, _, _ in
        out = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }; sem.signal()
    }.resume(); sem.wait(); return out
}

func accessToken() -> String? {
    guard var t = loadTok() else { log("not logged in"); return nil }
    if let a = t.access_token, let e = t.expires, e > Date().timeIntervalSince1970 + 60 { return a }
    guard let j = tokenRequest(["grant_type": "refresh_token", "refresh_token": t.refresh_token, "client_id": t.client_id]),
          let a = j["access_token"] as? String else { log("refresh failed"); return nil }
    t.access_token = a
    t.expires = Date().timeIntervalSince1970 + ((j["expires_in"] as? Double) ?? 3600)
    if let r = j["refresh_token"] as? String { t.refresh_token = r }
    saveTok(t); return a
}

func b64url(_ d: Data) -> String {
    d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}
func login(_ clientID: String) {
    var bytes = [UInt8](repeating: 0, count: 48); _ = SecRandomCopyBytes(kSecRandomDefault, 48, &bytes)
    let verifier = b64url(Data(bytes))
    let challenge = b64url(Data(SHA256.hash(data: verifier.data(using: .utf8)!)))
    var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
    c.queryItems = [.init(name: "client_id", value: clientID), .init(name: "response_type", value: "code"),
                    .init(name: "redirect_uri", value: redirect), .init(name: "scope", value: "playlist-read-private playlist-modify-private playlist-modify-public"),
                    .init(name: "code_challenge_method", value: "S256"), .init(name: "code_challenge", value: challenge)]
    let listener = try! NWListener(using: .tcp, on: 8898)
    listener.newConnectionHandler = { conn in
        conn.start(queue: .main)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { d, _, _, _ in
            let req = String(decoding: d ?? Data(), as: UTF8.self)
            let path = req.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            let code = URLComponents(string: "http://x" + path)?.queryItems?.first { $0.name == "code" }?.value
            var msg = "Login failed. Check the terminal."
            if let code, let j = tokenRequest(["grant_type": "authorization_code", "code": code, "redirect_uri": redirect,
                                               "client_id": clientID, "code_verifier": verifier]),
               let rt = j["refresh_token"] as? String {
                saveTok(Tok(client_id: clientID, refresh_token: rt, access_token: j["access_token"] as? String,
                            expires: Date().timeIntervalSince1970 + ((j["expires_in"] as? Double) ?? 3600)))
                msg = "Logged in. You can close this tab."
                print("Logged in.")
            } else if code != nil { print("Token exchange failed") }
            let resp = "HTTP/1.1 200 OK\r\nContent-Type: text/plain\r\nConnection: close\r\n\r\n\(msg)"
            conn.send(content: resp.data(using: .utf8), completion: .contentProcessed { _ in
                conn.cancel(); if code != nil { exit(0) } })
        }
    }
    listener.start(queue: .main)
    print("Opening browser to log in…")
    NSWorkspace.shared.open(c.url!)
    dispatchMain()
}

var hud: NSPanel?
var hudHide: DispatchWorkItem?
func notify(_ text: String, symbol: String, seconds: Double = 1.5) {
    DispatchQueue.main.async {
        hud?.orderOut(nil)
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let label = NSTextField(labelWithString: text)
        label.font = font; label.textColor = .labelColor
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!)
        icon.symbolConfiguration = .init(pointSize: 15, weight: .semibold)
        icon.contentTintColor = .secondaryLabelColor
        let textW = ceil(label.intrinsicContentSize.width)
        let w = min(500, 15 + 22 + 12 + textW + 24), h: CGFloat = 52
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let f = screen.visibleFrame
        let panel = NSPanel(contentRect: NSRect(x: f.midX - w / 2, y: f.minY + 80, width: w, height: h),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .statusBar; panel.isOpaque = false; panel.backgroundColor = .clear
        panel.hasShadow = true; panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        let fx = NSVisualEffectView(frame: NSRect(x: 0, y: 0, width: w, height: h))
        fx.material = .hudWindow; fx.blendingMode = .behindWindow; fx.state = .active
        fx.wantsLayer = true; fx.layer?.cornerRadius = h / 2; fx.layer?.masksToBounds = true
        icon.frame = NSRect(x: 15, y: (h - 22) / 2, width: 22, height: 22)
        label.frame = NSRect(x: 15 + 22 + 12, y: (h - label.intrinsicContentSize.height) / 2,
                             width: textW, height: label.intrinsicContentSize.height)
        fx.addSubview(icon); fx.addSubview(label)
        panel.contentView = fx
        panel.alphaValue = 0; panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.1; panel.animator().alphaValue = 1 }
        hud = panel
        hudHide?.cancel()
        let hide = DispatchWorkItem {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; panel.animator().alphaValue = 0 },
                                                 completionHandler: { panel.orderOut(nil) })
        }
        hudHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: hide)
    }
}

func spotify(_ method: String, _ path: String, query: [String: String] = [:], body: [String: Any]? = nil) -> (Int, [String: Any]?) {
    guard let tok = accessToken() else { return (401, nil) }
    var c = URLComponents(string: "https://api.spotify.com/v1" + path)!
    if !query.isEmpty { c.queryItems = query.map { .init(name: $0.key, value: $0.value) } }
    var r = URLRequest(url: c.url!); r.httpMethod = method
    r.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
    if let body { r.httpBody = try? JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
    let sem = DispatchSemaphore(value: 0); var out: (Int, [String: Any]?) = (0, nil)
    URLSession.shared.dataTask(with: r) { d, resp, _ in
        out = ((resp as? HTTPURLResponse)?.statusCode ?? 0, d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }); sem.signal()
    }.resume(); sem.wait(); return out
}

func shazamPlaylist() -> String? {
    var path = "/me/playlists"; var query: [String: String]? = ["limit": "50"]
    while true {
        let (code, j) = spotify("GET", path, query: query ?? [:])
        guard code == 200, let j else { return nil }
        for p in (j["items"] as? [[String: Any]]) ?? [] where (p["name"] as? String)?.lowercased().contains(playlistName) == true {
            return p["id"] as? String
        }
        guard let next = j["next"] as? String, let u = URLComponents(string: next) else { break }
        path = u.path.replacingOccurrences(of: "/v1", with: ""); query = Dictionary(uniqueKeysWithValues: (u.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }
    return nil
}

func findOnSpotify(_ title: String, _ artist: String, isrc: String?) -> String? {
    var queries = [String]()
    if let isrc { queries.append("isrc:\(isrc)") }
    queries.append("track:\(title) artist:\(artist)")
    for q in queries {
        let (_, j) = spotify("GET", "/search", query: ["q": q, "type": "track", "limit": "1"])
        if let u = (((j?["tracks"] as? [String: Any])?["items"] as? [[String: Any]])?.first)?["uri"] as? String { return u }
    }
    return nil
}

func shazamExit(_ text: String, ok: Bool) {
    log(text); notify(text, symbol: ok ? "checkmark" : "xmark", seconds: 2.5)
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.7) { exit(ok ? 0 : 1) }
}

func finishShazam(title: String, artist: String, isrc: String?) {
    DispatchQueue.global().async {
        guard accessToken() != nil else { shazamExit("Not logged in", ok: false); return }
        guard let uri = findOnSpotify(title, artist, isrc: isrc) else { shazamExit("\(title) – \(artist) (not on Spotify)", ok: false); return }
        guard let pl = shazamPlaylist() else { shazamExit("No playlist matching \(playlistName)", ok: false); return }
        let (code, _) = spotify("POST", "/playlists/\(pl)/items", body: ["uris": [uri]])
        if (200..<300).contains(code) { shazamExit("Added \(title) – \(artist)", ok: true); return }
        shazamExit(code == 401 || code == 403 ? "Not allowed (\(code)), log in again" : "Couldn't add \(title) (\(code))", ok: false)
    }
}

func audioProp<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ out: inout T) -> OSStatus {
    var addr = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size = UInt32(MemoryLayout<T>.size)
    return AudioObjectGetPropertyData(obj, &addr, 0, nil, &size, &out)
}

final class Listener {
    let gen = SHSignatureGenerator(); let q = DispatchQueue(label: "shazam")
    var done = false
    var tapID = AudioObjectID(kAudioObjectUnknown), aggID = AudioObjectID(kAudioObjectUnknown)
    var procID: AudioDeviceIOProcID?

    let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 44100, channels: 1, interleaved: false)!
    var converter: AVAudioConverter?

    func start() throws {
        func check(_ s: OSStatus, _ what: String) throws {
            if s != noErr { throw NSError(domain: "shazam", code: Int(s), userInfo: [NSLocalizedDescriptionKey: "\(what) failed (\(s))"]) }
        }
        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
        desc.name = "shazam-spotify"; desc.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(desc, &tapID), "tap")

        var outDev = AudioObjectID(kAudioObjectUnknown)
        try check(audioProp(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultSystemOutputDevice, &outDev), "output device")
        var uid: CFString = "" as CFString
        try check(audioProp(outDev, kAudioDevicePropertyDeviceUID, &uid), "output uid")
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "shazam-spotify", kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: uid as String, kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid as String]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: desc.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
        ]
        try check(AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID), "aggregate device")

        var asbd = AudioStreamBasicDescription()
        try check(audioProp(tapID, kAudioTapPropertyFormat, &asbd), "tap format")
        guard let fmt = AVAudioFormat(streamDescription: &asbd) else { throw NSError(domain: "shazam", code: 1) }
        converter = AVAudioConverter(from: fmt, to: outFmt)

        var peak: Float = 0
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggID, DispatchQueue.global()) { [self] _, inData, _, _, _ in
            guard let buf = AVAudioPCMBuffer(pcmFormat: fmt, bufferListNoCopy: inData, deallocator: nil), buf.frameLength > 0,
                  let converter,
                  let out = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: AVAudioFrameCount(Double(buf.frameLength) * 44100 / fmt.sampleRate) + 32) else { return }
            var fed = false
            converter.convert(to: out, error: nil) { _, status in
                if fed { status.pointee = .noDataNow; return nil }
                fed = true; status.pointee = .haveData; return buf
            }
            guard out.frameLength > 0 else { return }
            if let d = out.floatChannelData?[0] { for i in 0..<Int(out.frameLength) { peak = max(peak, abs(d[i])) } }
            q.async { if !self.done { try? self.gen.append(out, at: nil) } }
        }, "io proc")
        try check(AudioDeviceStart(aggID, procID), "start")
        for t in [5.0, 8.0, 11.0] { q.asyncAfter(deadline: .now() + t) { self.attempt(last: t == 11) } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            if peak == 0 { log("shazam: heard only silence (nothing playing, or audio permission missing)") }
        }
    }
    func stop() {
        if let procID { AudioDeviceStop(aggID, procID); AudioDeviceDestroyIOProcID(aggID, procID) }
        AudioHardwareDestroyAggregateDevice(aggID); AudioHardwareDestroyProcessTap(tapID)
    }

    func attempt(last: Bool) {
        guard !done else { return }
        let sig = gen.signature()
        if let t = lookup(sig) {
            done = true; stop(); finishShazam(title: t.title, artist: t.artist, isrc: t.isrc)
        } else if last { done = true; stop(); shazamExit("No match", ok: false) }
    }
    func lookup(_ sig: SHSignature) -> (title: String, artist: String, isrc: String?)? {
        let raw = sig.dataRepresentation.dropFirst(12)
        let body: [String: Any] = [
            "timezone": TimeZone.current.identifier,
            "signature": ["uri": "data:audio/vnd.shazam.sig;base64," + raw.base64EncodedString(), "samplems": Int(sig.duration * 1000)],
            "timestamp": Int(Date().timeIntervalSince1970 * 1000), "context": [String: String](),
            "geolocation": ["altitude": 300, "latitude": 45, "longitude": 2],
        ]
        let url = "https://amp.shazam.com/discovery/v5/en-US/US/iphone/-/tag/\(UUID().uuidString)/\(UUID().uuidString)"
            + "?sync=true&webv3=true&sampling=true&connected=&shazamapiversion=v3&sharehub=true&hubv5minorversion=v5.1&hidelb=true&video=v3"
        var r = URLRequest(url: URL(string: url)!); r.httpMethod = "POST"
        r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        for (k, v) in ["Content-Type": "application/json", "X-Shazam-Platform": "IPHONE", "X-Shazam-AppVersion": "14.1.0",
                       "Accept-Language": "en", "User-Agent": "Shazam/14.1.0 iPhone"] { r.setValue(v, forHTTPHeaderField: k) }
        let sem = DispatchSemaphore(value: 0); var out: [String: Any]?; var status = 0
        URLSession.shared.dataTask(with: r) { d, resp, err in
            status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            out = d.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            if status != 200 { log("shazam: HTTP \(status) \(err?.localizedDescription ?? "")") }
            sem.signal()
        }.resume(); sem.wait()
        guard let t = out?["track"] as? [String: Any], let title = t["title"] as? String else { return nil }
        return (title, t["subtitle"] as? String ?? "Unknown", t["isrc"] as? String)
    }
}

func shazam() {
    NSApplication.shared.setActivationPolicy(.prohibited)
    notify("Listening…", symbol: "waveform", seconds: 12)
    let l = Listener()
    do { try l.start() } catch {
        log("\(error)"); shazamExit("Allow System Audio Recording for Raycast", ok: false); NSApplication.shared.run(); return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 25) { l.stop(); shazamExit("No match", ok: false) }
    NSApplication.shared.run()
}

let args = CommandLine.arguments
if args.count >= 3, args[1] == "login" { login(args[2]) } else {
    if let i = args.firstIndex(of: "--playlist"), i + 1 < args.count { playlistName = args[i + 1].lowercased() }
    shazam()
}
