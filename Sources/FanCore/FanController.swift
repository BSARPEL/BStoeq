import Foundation

/// Takes the fans from macOS and gives them back. Runs as root in the helper.
///
/// On these Macs taking a fan means that macOS no longer reacts to heat. So this class never leaves the Mac in between:
/// either it holds every fan and watches the temperature itself, or everything is back with macOS. The flag "Ftst",
/// which keeps macOS from interfering, must not stay behind: with it the fans would no longer follow the temperature.
public final class FanController {
    public enum State: Int, Sendable {
        case idle
        /// Waiting until macOS lets go; this can take more than ten seconds.
        case taking
        case holding
        /// Another program holds the fans.
        case busy
        /// The Mac did not let go; the fans are with macOS.
        case refused
        /// Not all fans went back yet. Tried again until they do.
        case releasing
    }
    public private(set) var state = State.idle
    /// Full speed because of the temperature, whatever was asked for.
    public private(set) var overheated = false

    static let patience: TimeInterval = 35
    /// How long macOS keeps the fans for itself after it refused, longer each time: an attempt switches its own control off.
    static let pauses: [TimeInterval] = [30, 60, 120, 300]
    private var refusals = 0, refusedUntil = Date.distantPast
    private let smc: SMCAccess
    private let clock: () -> Date
    /// Remembers on disk that the fans are held, so that a restarted helper gives them back.
    private let mark: (Bool) -> Void
    private let hottest: () -> Double?
    private var wanted: [Int: Double] = [:]
    private var leaseEnds = Date.distantPast
    private var began = Date.distantPast
    private var hotReadings = 0, blindReadings = 0
    private var owns = false

    public init(smc: SMCAccess, clock: @escaping () -> Date = { Steady.now }, hottest: @escaping () -> Double?, mark: @escaping (Bool) -> Void) {
        self.smc = smc; self.clock = clock; self.hottest = hottest; self.mark = mark
    }

    // MARK: Reading

    private static func modeKey(_ fan: Int, _ smc: SMCAccess) -> String? { ["F\(fan)Md", "F\(fan)md"].first { smc.read($0) != nil } }
    public static func fans(_ smc: SMCAccess) -> [Fan] {
        guard let count = smc.read("FNum")?.number, count >= 1 else { return [] }
        return (0..<min(FanLimits.most, Int(count))).compactMap { id in
            guard let speed = smc.read("F\(id)Ac")?.number, let low = smc.read("F\(id)Mn")?.number, let high = smc.read("F\(id)Mx")?.number,
                  speed.isFinite, (0..<20000).contains(speed), low >= 0, high > low, high < 20000 else { return nil }
            return Fan(id: id, speed: speed, lowest: low, highest: high, forced: modeKey(id, smc).flatMap { smc.read($0)?.number } == 1, target: smc.read("F\(id)Tg")?.number)
        }
    }
    /// Who has each fan, by the key that says so. nil: at least one gave no answer.
    private static func modes(_ smc: SMCAccess) -> [String: Double]? {
        guard let count = smc.read("FNum")?.number else { return nil }
        var modes: [String: Double] = [:]
        for id in 0..<min(FanLimits.most, max(0, Int(count))) {
            guard let key = modeKey(id, smc), let mode = smc.read(key)?.number else { return nil }
            modes[key] = mode
        }
        return modes
    }
    /// Whether some program, not macOS, is in charge of the fans. As long as nobody answers, they count as taken.
    public static func taken(_ smc: SMCAccess) -> Bool { modes(smc)?.values.contains(1) ?? true || smc.read(flag)?.number == 1 }

    // MARK: Asking

    /// Speeds in rounds per minute by fan. An empty request gives everything back. Call it again before the lease ends.
    @discardableResult public func hold(_ speeds: [Int: Double], force: Bool = false) -> State {
        let fans = Self.fans(smc), valid = speeds.filter { entry in entry.value.isFinite && fans.contains { $0.id == entry.key } }
        guard !valid.isEmpty else { if !isSilent { release() }; return state }
        if !owns {
            if state == .releasing { return state }
            if !force, clock() < refusedUntil { state = .refused; return state }
            // Without eyes, or without a way to look whether they went back, it must not even begin.
            guard let modes = Self.modes(smc), hottest() != nil else { state = .refused; return state }
            if !force, Self.taken(smc) { state = .busy; return state }
            owns = true; owed = modes.keys.sorted() + (smc.read(Self.flag) != nil ? [Self.flag] : []); mark(true); began = clock(); hotReadings = 0; blindReadings = 0; overheated = false; state = .taking
        }
        // A fan nobody asked for would stand still in the heat, because macOS regulates none of them now: it goes along with the others.
        let share = valid.map { id, speed in fans.first { $0.id == id }!.percent(speed: speed) }.max() ?? 100
        wanted = Dictionary(uniqueKeysWithValues: fans.map { fan in (fan.id, min(fan.highest, max(fan.lowest, valid[fan.id] ?? fan.speed(percent: share)))) })
        leaseEnds = clock().addingTimeInterval(FanLimits.lease)
        step()
        return state
    }

    /// Call it about once a second, more often while `state` is `.taking` or `.releasing`.
    public func tick() {
        switch state {
        case .taking, .holding:
            if clock() >= leaseEnds { release(); return }
            watchHeat()
            // macOS has let go already, but no fan obeys yet: nobody would react to the heat.
            if owns, state == .taking, overheated { giveUp() }
            if owns { step() }
        case .releasing: finishRelease()
        case .idle, .busy, .refused: break
        }
    }

    public func release() {
        guard owns else { if state != .releasing { state = .idle }; return }
        owns = false; wanted = [:]; overheated = false; began = clock(); state = .releasing
        finishRelease()
    }
    /// After a crash: nobody holds anything any more, but the Mac may still be in the state the crash left behind.
    public func recover() { owns = true; owed = []; release() }

    // MARK: Doing

    private func watchHeat() {
        guard let hottest = hottest() else {
            blindReadings += 1
            // Without eyes this must not go on.
            if blindReadings >= 5 { giveUp() }
            return
        }
        blindReadings = 0
        if hottest >= FanLimits.danger { hotReadings += 1; if hotReadings >= 3 { overheated = true } }
        else { hotReadings = 0; if hottest < FanLimits.danger - FanLimits.relief { overheated = false } }
    }

    /// Nothing can be done until the controller answers again; the lease goes on running out.
    private var isSilent: Bool { owns && smc.read("FNum") == nil }
    private func step() {
        let fans = Self.fans(smc)
        guard !fans.isEmpty else { if !isSilent { release() }; return }
        var all = true
        for fan in fans {
            guard let key = Self.modeKey(fan.id, smc) else { all = false; continue }
            if smc.read(key)?.number != 1, !write(key, 1) {
                all = false
                // The Mac refuses while its own control is running; this flag asks that control to step aside.
                if smc.read(Self.flag)?.number == 0 { if !owed.contains(Self.flag) { owed.append(Self.flag) }; _ = write(Self.flag, 1) }
                continue
            }
            let target = overheated ? fan.highest : wanted[fan.id] ?? fan.highest
            if let now = smc.read("F\(fan.id)Tg")?.number, abs(now - target) < 1 { continue }
            if !write("F\(fan.id)Tg", target) { all = false }
        }
        if all { state = .holding; began = clock(); refusals = 0; return }
        // Lost while holding: the time starts with the first failure, not with the last success long ago.
        if state == .holding { state = .taking; began = clock() }
        if clock().timeIntervalSince(began) > Self.patience { giveUp() }
    }
    private func giveUp() {
        refusedUntil = clock().addingTimeInterval(Self.pauses[min(refusals, Self.pauses.count - 1)]); refusals += 1
        release()
        if state == .idle { state = .refused } else { gaveUp = true }
    }
    /// After waking up everything may be different.
    public func forgive() { refusals = 0; refusedUntil = .distantPast }
    private var gaveUp = false
    /// Newer Macs do without it.
    private static let flag = "Ftst"
    /// The keys that say whether macOS has everything back: one for each fan and, last, the flag.
    private var owed: [String] = []
    /// The last attempt to give everything back.
    private var tried = Date.distantPast

    private func finishRelease() {
        // Only the time in which somebody tried counts, not a night asleep.
        if clock().timeIntervalSince(tried) > 5 { began = clock() }
        tried = clock()
        // After a crash nobody knows what was taken. A key that this Mac does not have never answers; any other may only be late.
        if owed.isEmpty {
            let keys = Set(smc.keys())
            // The list has a gap where the controller fell silent. Once it answers again, each key is asked itself.
            guard !keys.isEmpty, smc.read("FNum") != nil else { began = clock(); return }
            owed = ((0..<FanLimits.most).flatMap { ["F\($0)Md", "F\($0)md"] } + [Self.flag]).filter { keys.contains($0) || smc.read($0) != nil }
        }
        // The flag even when a fan refuses: with it macOS would stay away for good.
        for key in owed where smc.read(key)?.number == 1 { _ = write(key, 0) }
        let answers = owed.map { smc.read($0)?.number }
        // No answer does not mean that macOS has the fans again. It is asked until there is one, however long that takes.
        guard !answers.contains(nil) else { began = clock(); return }
        if !answers.contains(1) { mark(false); owed = []; state = gaveUp ? .refused : .idle; gaveUp = false; return }
        // Another program takes them again and again, or the Mac refuses. The mark stays, so the next start tries once more.
        if clock().timeIntervalSince(began) > 60 { state = .busy; gaveUp = false; return }
        // Nobody regulates a fan that will not go back, so it had better run than stand still.
        if clock().timeIntervalSince(began) > 5 { for fan in Self.fans(smc) where fan.forced { _ = write("F\(fan.id)Tg", fan.highest) } }
    }
    private func write(_ key: String, _ number: Double) -> Bool {
        guard let type = smc.read(key)?.type, let value = SMCValue.encode(number, type: type) else { return false }
        return smc.write(key, value)
    }
}
