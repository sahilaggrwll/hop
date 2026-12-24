import AppKit
import AudioToolbox

/// Follows whatever the Mac is playing, in any app, while a phone is connected.
///
/// macOS gives this information only to its own programs, so one of them, osascript, reads it for us.
/// It runs only when something is playing. If Apple closes this, titles stop but the buttons still work.
final class NowPlaying {
    struct Track: Equatable {
        var title = "", artist = "", playing = false
        /// In milliseconds, or -1 when the app doesn't say.
        var duration = -1, position = -1
    }

    private(set) var track = Track()
    private(set) var art = ""
    /// The flag is true when the cover art changed too.
    var onChange: (Bool) -> Void = { _ in }

    private var timer: Timer?
    private var reader: Process?
    private var partial = Data()
    private var lastPlaying = Date.distantPast
    private var retryAfter = Date.distantPast
    private var lastPosition = (at: Date(), value: -1)

    func start() {
        timer?.invalidate()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.check() }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        check()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        stopReading()
    }

    private func check() {
        if isMakingSound() { lastPlaying = Date() }
        if reader == nil, Date() > retryAfter, Date().timeIntervalSince(lastPlaying) < 5 { startReading() }
        // Paused for a while: take the controls off the phone, as the phone does for its own music.
        if Date().timeIntervalSince(lastPlaying) > 600 { stopReading() }
    }

    private func isMakingSound() -> Bool {
        var device = AudioDeviceID(kAudioObjectUnknown), running: UInt32 = 0
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return false }
        address.mSelector = kAudioDevicePropertyDeviceIsRunningSomewhere
        size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &running) == noErr && running != 0
    }

    // MARK: - Reading

    private func startReading() {
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/osascript")
        process.arguments = ["-l", "JavaScript", "-e", Self.script]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async { if self?.reader === process { self?.receive(data) } }
        }
        let started = Date()
        process.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.reader === process else { return }
                self.reader = nil
                // Ending at once means this macOS doesn't allow it, so don't keep trying.
                if Date().timeIntervalSince(started) < 5 { self.retryAfter = Date() + 600 }
            }
        }
        partial = Data()
        guard (try? process.run()) != nil else { return }
        reader = process
    }

    private func stopReading() {
        let old = reader
        reader = nil
        old?.terminate()
        guard track != Track() else { return }
        track = Track()
        art = ""
        onChange(true)
    }

    private func receive(_ data: Data) {
        partial += data
        while let end = partial.firstIndex(of: 10) {
            let line = partial[partial.startIndex..<end]
            partial = Data(partial[partial.index(after: end)...])
            if let item = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { update(item) }
        }
    }

    private func update(_ item: [String: Any]) {
        var new = Track()
        new.title = item["title"] as? String ?? ""
        new.artist = item["artist"] as? String ?? ""
        new.playing = item["playing"] as? Bool ?? false
        new.duration = item["duration"] as? Int ?? -1
        new.position = item["position"] as? Int ?? -1
        if new.playing { lastPlaying = Date() }

        var artChanged = false
        if let picture = item["art"] as? String {
            art = Self.shrink(picture)
            artChanged = true
        }
        // The phone moves the progress bar along by itself, so it only needs to hear about jumps.
        let elapsed = track.playing ? Int(Date().timeIntervalSince(lastPosition.at) * 1000) : 0
        let jumped = abs(lastPosition.value + elapsed - new.position) > 3000
        var old = track
        old.position = new.position
        guard old != new || jumped || artChanged else { return }
        track = new
        lastPosition = (Date(), new.position)
        onChange(artChanged)
    }

    /// Cover art can be several megabytes. The phone shows it small.
    private static func shrink(_ base64: String) -> String {
        guard let data = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
              let image = NSImage(data: data), image.size.width > 0, image.size.height > 0 else { return "" }
        let side = 320
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return "" }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        // Fill the square, cutting off the sides of a wide video picture
        let scale = CGFloat(side) / min(image.size.width, image.size.height)
        let size = NSSize(width: image.size.width * scale, height: image.size.height * scale)
        image.draw(in: NSRect(
            x: (CGFloat(side) - size.width) / 2, y: (CGFloat(side) - size.height) / 2, width: size.width, height: size.height))
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.base64EncodedString() ?? ""
    }

    /// Prints a line of JSON each second. Cover art is included only when it changes. Ends with Hop, and
    /// after half an hour in any case to give back memory; Hop starts another if music is still playing.
    private static let script = """
    ObjC.import('Foundation')
    ObjC.bindFunction('getppid', ['int', []])
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework/').load
    const request = $.NSClassFromString('MRNowPlayingRequest')
    let player = null
    try { // for the cover art, which the plain request leaves out
        const wanted = $.NSClassFromString('MRPlaybackQueueRequest').defaultPlaybackQueueRequest
        wanted.artworkWidth = wanted.artworkHeight = 320
        wanted.includeMetadata = true
        const setup = $.NSClassFromString('MRNowPlayingControllerConfiguration').alloc
            .initWithDestination($.NSClassFromString('MRDestination').localDestination)
        setup.playbackQueueRequest = wanted
        setup.requestPlaybackQueue = true
        player = $.NSClassFromString('MRNowPlayingController').alloc.initWithConfiguration(setup)
        player.beginLoadingUpdates
    } catch (e) { player = null }
    function cover(title) {
        try {
            const item = player.response.playbackQueue.contentItems.objectAtIndex(0)
            const same = ObjC.unwrap(item.nowPlayingInfo.valueForKey('kMRMediaRemoteNowPlayingInfoTitle')) === title
            const data = item.artwork.imageData
            return same && !data.isNil() && data.length > 0 ? data : null
        } catch (e) { return null }
    }
    const out = $.NSFileHandle.fileHandleWithStandardOutput
    let shown = null
    for (let i = 0; i < 1800 && $.getppid() !== 1; i++) {
        const line = {}
        try {
            const info = request.localNowPlayingItem.nowPlayingInfo
            const get = key => ObjC.unwrap(info.valueForKey('kMRMediaRemoteNowPlayingInfo' + key))
            line.title = get('Title') || ''
            line.artist = get('Artist') || ''
            line.playing = !!request.localIsPlaying
            const duration = get('Duration'), elapsed = get('ElapsedTime'), at = get('Timestamp')
            if (duration > 0 && isFinite(duration)) line.duration = Math.round(duration * 1000)
            if (elapsed >= 0 && at) {
                const since = line.playing ? (Date.now() - at.getTime()) * (get('PlaybackRate') || 1) : 0
                line.position = Math.round(elapsed * 1000 + since)
            }
            const art = cover(line.title), size = art ? Number(art.length) : 0
            const now = line.title + '|' + line.artist + '|' + size
            if (now !== shown) {
                line.art = art ? art.base64EncodedStringWithOptions(0).js : ''
                shown = now
            }
        } catch (e) { line.title = '' }
        out.writeData($(JSON.stringify(line) + '\\n').dataUsingEncoding(4))
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(1))
    }
    """
}
