import Foundation

/// What macOS itself reports as "now playing": browsers, VLC, Podcasts and so on.
struct NowPlayingReport: Codable, Equatable {
    var bundle: String
    var name = ""
    var title = ""
    var artist = ""
    var album = ""
    var duration = 0.0
    var elapsed = 0.0
    /// When `elapsed` was measured, in seconds since 1970.
    var stamp = 0.0
    var rate = 0.0
    var playing = false

    func position(at now: Date = .now) -> Double {
        let p = playing && stamp > 0 ? elapsed + max(0, now.timeIntervalSince1970 - stamp) * (rate > 0 ? rate : 1) : elapsed
        return duration > 0 ? min(max(p, 0), duration) : max(p, 0)
    }
}

/// Reads the system's now playing state through the private MediaRemote framework.
/// Since macOS 15.4 ordinary apps get no answer, but the built-in `osascript` does, so one small
/// helper process asks for it and prints a JSON line whenever something changes. It sleeps until macOS reports a change,
/// and looks on its own now and then in case a report got lost.
/// Commands can be sent directly. Cover images are not available this way.
@MainActor final class SystemNowPlaying {
    static let shared = SystemNowPlaying()
    var onReport: ((NowPlayingReport?) -> Void)?
    private var process: Process?
    private var buffer = Data()
    private var wanted = false
    private var startedAt = Date.distantPast
    private var quickFailures = 0

    private static let script = """
    ObjC.import('Foundation'); ObjC.import('unistd');
    function run() {
      $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load;
      let told = false;
      try {
        ObjC.bindFunction('MRMediaRemoteRegisterForNowPlayingNotifications', ['void', ['id']]);
        $.MRMediaRemoteRegisterForNowPlayingNotifications($.NSOperationQueue.mainQueue.underlyingQueue);
        told = true;
      } catch (e) {}
      const R = $.NSClassFromString('MRNowPlayingRequest');
      if (R.isNil()) return;
      const out = $.NSFileHandle.fileHandleWithStandardOutput, P = 'kMRMediaRemoteNowPlayingInfo';
      const parent = $.getppid(), begin = Date.now();
      let last = null;
      // Ends with Karb, and restarts now and then so the script host cannot pile up memory.
      while ($.getppid() === parent && Date.now() - begin < 1800000) {
        let r = {bundle: ''};
        try {
          const path = R.localNowPlayingPlayerPath, item = R.localNowPlayingItem;
          if (!path.isNil() && !item.isNil()) {
            const c = path.client, info = item.nowPlayingInfo;
            const str = v => v.isNil() ? '' : String(ObjC.unwrap(v));
            const get = k => info.valueForKey(P + k);
            const num = k => { const v = get(k); return v.isNil() ? 0 : Number(ObjC.unwrap(v)) || 0; };
            const parentID = str(c.parentApplicationBundleIdentifier), t = get('Timestamp');
            r = {bundle: parentID || str(c.bundleIdentifier), name: str(c.displayName), title: str(get('Title')), artist: str(get('Artist')),
                 album: str(get('Album')), duration: num('Duration'), elapsed: num('ElapsedTime'),
                 stamp: t.isNil() ? 0 : Number(t.timeIntervalSince1970), rate: num('PlaybackRate'), playing: Boolean(R.localIsPlaying)};
          }
        } catch (e) {}
        const s = JSON.stringify(r);
        if (s !== last) { last = s; out.writeData($(s + '\\n').dataUsingEncoding($.NSUTF8StringEncoding)); }
        if (told) $.NSRunLoop.currentRunLoop.runModeBeforeDate($.NSDefaultRunLoopMode, $.NSDate.dateWithTimeIntervalSinceNow(4));
        // Several reports come at once, and the last one counts. This also keeps the loop slow should the wait ever fail.
        $.usleep(told ? 150000 : 1000000);
      }
    }
    """

    func start() {
        guard !Demo.active else { return }
        wanted = true
        launch()
    }

    func stop() {
        wanted = false
        let p = process
        process = nil
        p?.terminate()
        onReport?(nil)
    }

    private func launch() {
        guard wanted, process == nil else { return }
        let p = Process(), pipe = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-l", "JavaScript", "-e", Self.script]
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        buffer = Data()
        pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            if d.isEmpty { h.readabilityHandler = nil; return }
            DispatchQueue.main.async { MainActor.assumeIsolated { if self?.process === p { self?.receive(d) } } }
        }
        p.terminationHandler = { [weak self] p in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.ended(p) } }
        }
        startedAt = .now
        do { try p.run(); process = p } catch { process = nil }
    }

    private func ended(_ p: Process) {
        guard process === p else { return }
        process = nil
        // Give up when the helper keeps failing, for example after a macOS update.
        quickFailures = Date.now.timeIntervalSince(startedAt) < 10 ? quickFailures + 1 : 0
        guard quickFailures < 3 else { onReport?(nil); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { MainActor.assumeIsolated { self.launch() } }
    }

    private func receive(_ d: Data) {
        buffer.append(d)
        while let nl = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<nl])
            buffer.removeSubrange(buffer.startIndex...nl)
            onReport?(Self.parse(line))
        }
    }

    nonisolated static func parse(_ line: Data) -> NowPlayingReport? {
        guard let j = try? JSONSerialization.jsonObject(with: line) as? [String: Any], let b = j["bundle"] as? String, !b.isEmpty else { return nil }
        func s(_ k: String) -> String { j[k] as? String ?? "" }
        func n(_ k: String) -> Double { let v = (j[k] as? NSNumber)?.doubleValue ?? 0; return v.isFinite ? v : 0 }
        return NowPlayingReport(bundle: b, name: s("name"), title: s("title"), artist: s("artist"), album: s("album"), duration: n("duration"),
                                elapsed: n("elapsed"), stamp: n("stamp"), rate: n("rate"), playing: j["playing"] as? Bool ?? false)
    }

    // MARK: Commands

    enum Command: Int { case pause = 1, toggle = 2, next = 4, previous = 5 }
    private typealias Send = @convention(c) (Int, NSDictionary?) -> Bool
    private typealias Seek = @convention(c) (Double) -> Void
    private static let library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW)
    func send(_ c: Command) { if let p = dlsym(Self.library, "MRMediaRemoteSendCommand") { _ = unsafeBitCast(p, to: Send.self)(c.rawValue, nil) } }
    func seek(_ s: Double) { if let p = dlsym(Self.library, "MRMediaRemoteSetElapsedTime") { unsafeBitCast(p, to: Seek.self)(s) } }
}
