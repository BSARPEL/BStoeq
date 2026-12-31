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
        /// Another program holds the fans, or they did not all go back; then they are asked again now and then.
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
            settleStrayFlag()
            if !force, clock() < refusedUntil { state = .refused; return state }
            // Without eyes, or without a way to look whether they went back, it must not even begin.
            guard let modes = Self.modes(smc), hottest() != nil else { state = .refused; return state }
            if !force, Self.taken(smc) { state = .busy; return state }
            owns = true; owed = modes.keys.sorted() + (smc.read(Self.flag) != nil ? [Self.flag] : []); handBack = nil; mark(true); began = clock(); hotReadings = 0; blindReadings = 0; overheated = false; state = .taking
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
        case .idle, .busy, .refused: settleStrayFlag(); handBackAgain()
        }
    }
    /// Something is not put right yet: a flag left alone, or fans that did not all go back. The helper must not end before.
    /// A flag that could not be undone several times, or a controller that fell silent, is no reason to stay any longer.
    /// The same holds for a hand-back that left only the flag: the mark stays, so the next start of the helper undoes it.
    public var unsettled: Bool {
        strayFlag.map { $0.failures < Self.strayAttempts && clock().timeIntervalSince($0.seen) <= 5 } == true
            || (!owns && handBack.map { $0.keys != [Self.flag] || $0.count < Self.strayAttempts } == true)
    }

    public func release() {
        // A fan that did not go back is still owed, whoever stops asking.
        guard owns else { if state != .releasing, owed.isEmpty { state = .idle }; return }
        owns = false; wanted = [:]; overheated = false; began = clock(); state = .releasing
        finishRelease()
    }
    /// After a crash: nobody holds anything any more, but the Mac may still be in the state the crash left behind.
    public func recover() { owns = true; owed = []; handBack = nil; release() }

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
    static let flag = "Ftst"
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
        if !answers.contains(1) { mark(false); owed = []; handBack = nil; state = gaveUp ? .refused : .idle; gaveUp = false; return }
        // Another program takes them again and again, or the Mac refuses. Only what BStoeq left alone is tried again later; the mark stays.
        if clock().timeIntervalSince(began) > 60 {
            state = .busy; gaveUp = false
            if let left = leftBehind() { handBack = (left, 1, clock().addingTimeInterval(Self.pauses[0])) } else { leaveToOthers() }
            return
        }
        // Nobody regulates a fan that will not go back, so it had better run than stand still.
        if clock().timeIntervalSince(began) > 5 { for fan in Self.fans(smc) where fan.forced { _ = write("F\(fan.id)Tg", fan.highest) } }
    }
    /// After a hand-back that did not finish, it is tried again, less and less often: a fan may go back later.
    /// The keys BStoeq left taken, the attempts so far and the next one. nil: nothing is tried, because another program is at work.
    private var handBack: (keys: Set<String>, count: Int, next: Date)?
    /// The keys that are still taken, if nobody but BStoeq can have left them so: every fan taken still runs at the full speed
    /// BStoeq gave it while handing back. A fan at another speed is somebody else's.
    private func leftBehind() -> Set<String>? {
        guard Self.fans(smc).allSatisfy({ fan in !fan.forced || fan.target.map { abs($0 - fan.highest) < 1 } == true }) else { return nil }
        return Set(owed.filter { smc.read($0)?.number == 1 })
    }
    /// Left alone for good. The mark stays: a fan that only looks like another program's may still be BStoeq's own,
    /// and one left forced at an unknown speed is worse than the next start giving everything back once.
    private func leaveToOthers() { handBack = nil }
    private func handBackAgain() {
        guard !owns, let left = handBack, clock() >= left.next else { return }
        // Without an answer a key reads as not taken, and the one that answers later as taken since: nothing is known until then.
        guard Self.modes(smc) != nil, owed.allSatisfy({ smc.read($0) != nil }) else { return }
        // A key taken since, or a fan at another speed: another program holds the fans now, and writing 0 would take them from it.
        guard let now = leftBehind(), now.isSubset(of: left.keys) else { leaveToOthers(); return }
        handBack = (now, left.count + 1, clock().addingTimeInterval(Self.pauses[min(left.count, Self.pauses.count - 1)]))
        finishRelease()
    }

    /// Longer than anybody needs after setting the flag to take a fan.
    public static let strayPatience: TimeInterval = 60
    /// Vain attempts to undo it after which the helper may end; it goes on trying while it runs anyway.
    static let strayAttempts = 3
    /// When the flag was last seen alone, when it is undone next, and how often that failed.
    private var strayFlag: (seen: Date, next: Date, failures: Int)?
    /// The flag without a taken fan helps nobody, but macOS does not react to heat while it is set. Whoever left it, it goes after a while.
    private func settleStrayFlag() {
        guard !owns else { strayFlag = nil; return }
        // Without an answer nothing is known, neither that it is alone nor that it is gone.
        guard let modes = Self.modes(smc), let flag = smc.read(Self.flag)?.number else { return }
        guard flag == 1, !modes.values.contains(1) else { strayFlag = nil; return }
        let now = clock()
        // Only the time in which somebody looked counts, not a night asleep.
        guard var stray = strayFlag, now.timeIntervalSince(stray.seen) <= 5 else { strayFlag = (now, now.addingTimeInterval(Self.strayPatience), 0); return }
        stray.seen = now
        // Set again afterwards, it waits as long once more: nobody is fought.
        if now > stray.next {
            if write(Self.flag, 0) { strayFlag = nil; return }
            // A Mac that refuses now may not later; it is asked less and less often, as after a refusal to let go.
            stray.next = now.addingTimeInterval(Self.pauses[min(stray.failures, Self.pauses.count - 1)]); stray.failures += 1
        }
        strayFlag = stray
    }
    private func write(_ key: String, _ number: Double) -> Bool {
        guard let type = smc.read(key)?.type, let value = SMCValue.encode(number, type: type) else { return false }
        return smc.write(key, value)
    }
}
