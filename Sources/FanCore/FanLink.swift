import Foundation

/// What the app and its helper say to each other. It is deliberately this small: no names of keys, no paths, no texts.
/// Whoever gets hold of the connection can do no more than choose a speed the fans are made for.
@objc public protocol FanHelperProtocol {
    /// The helper's own version and `FanController.State`.
    func status(_ reply: @escaping (_ version: Int, _ state: Int, _ overheated: Bool) -> Void)
    /// Rounds per minute, one for each fan in order; a negative number leaves the choice to the helper.
    func hold(_ speeds: [Double], force: Bool, reply: @escaping (_ state: Int, _ overheated: Bool) -> Void)
    func release(_ reply: @escaping (_ state: Int) -> Void)
}

public enum FanHelper {
    /// Raise it with every change of the helper; the app then offers to replace the installed one.
    public static let version = 2
    public static let label = "local.barlet.fanhelper"
    public static let executable = "BStoeqFanHelper"
    public static let toolPath = "/Library/PrivilegedHelperTools/local.barlet.fanhelper"
    public static let plistPath = "/Library/LaunchDaemons/local.barlet.fanhelper.plist"
    /// Exists while the fans are held. It outlives a crash of the whole Mac: the helper looks for it at every start.
    public static let markPath = "/Library/PrivilegedHelperTools/local.barlet.fanhelper.held"
    public static var interface: NSXPCInterface { NSXPCInterface(with: FanHelperProtocol.self) }

    /// The launchd job. Only code that meets `client` may talk to the helper; the file belongs to root, so nobody else can change that.
    public static func plist(client: String) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: [
            "Label": label, "ProgramArguments": [toolPath, "--client", client], "MachServices": [label: true],
            // Started with the Mac and after a crash, to give the fans back if need be; otherwise it runs only while it is needed.
            "RunAtLoad": true, "KeepAlive": ["SuccessfulExit": false], "ExitTimeOut": 15, "ProcessType": "Interactive"
        ] as [String: Any], format: .xml, options: 0)
    }
}

/// Serves one or more connections with one controller. Everything happens on `queue`.
public final class FanService: NSObject, FanHelperProtocol, NSXPCListenerDelegate {
    public let queue = DispatchQueue(label: "local.barlet.fanhelper")
    public let controller: FanController
    private var connections = 0
    private var timer: DispatchSourceTimer?
    private var lastUse = Steady.now
    private var asleep = false
    /// The helper is about to end; nothing may take the fans any more.
    private var closing = false
    /// Called when nobody has needed the helper for a while.
    public var onIdle: (() -> Void)?

    public init(controller: FanController) { self.controller = controller }

    public func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.25, repeating: 0.25, leeway: .milliseconds(50))
        var beat = 0
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            beat += 1
            let hurry = [.taking, .releasing].contains(self.controller.state)
            if hurry || beat % 4 == 0 { self.controller.tick() }
            // Ended now, it would leave behind what it alone still sets right.
            let resting = [.idle, .busy, .refused].contains(self.controller.state) && !self.controller.unsettled
            if self.connections > 0 || !resting { self.lastUse = Steady.now }
            else if Steady.now.timeIntervalSince(self.lastUse) > 30 { self.closing = true; self.onIdle?() }
        }
        timer.resume(); self.timer = timer
    }
    /// Nothing may take the fans between the hand-back and the sleep itself.
    public func wake() { queue.async { self.asleep = false; self.controller.forgive() } }
    /// Gives everything back and waits for it; for sleep and for the end of the helper.
    public func releaseNow(seconds: TimeInterval, sleeping: Bool) {
        queue.sync {
            if sleeping { asleep = true } else { closing = true }
            controller.release()
            let end = Steady.now.addingTimeInterval(seconds)
            while controller.state == .releasing, Steady.now < end { usleep(100_000); controller.tick() }
        }
    }

    public func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = FanHelper.interface; connection.exportedObject = self
        // Both can be reported for one connection.
        var open = true
        let ended: () -> Void = { [weak self] in
            self?.queue.async {
                guard open, let self else { return }
                open = false; self.connections -= 1
                if self.connections == 0 { self.controller.release() }
            }
        }
        connection.invalidationHandler = ended; connection.interruptionHandler = ended
        queue.async { self.connections += 1 }
        connection.resume()
        return true
    }

    public func status(_ reply: @escaping (Int, Int, Bool) -> Void) { queue.async { reply(FanHelper.version, self.controller.state.rawValue, self.controller.overheated) } }
    public func hold(_ speeds: [Double], force: Bool, reply: @escaping (Int, Bool) -> Void) {
        queue.async {
            let wanted = Dictionary(uniqueKeysWithValues: speeds.prefix(FanLimits.most).enumerated().filter { $1.isFinite && $1 >= 0 }.map { ($0, $1) })
            let state = self.asleep || self.closing ? self.controller.state : self.controller.hold(wanted, force: force)
            reply(state.rawValue, self.controller.overheated)
        }
    }
    public func release(_ reply: @escaping (Int) -> Void) { queue.async { self.controller.release(); reply(self.controller.state.rawValue) } }
}
