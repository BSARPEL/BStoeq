import FanCore
import Foundation
import IOKit.pwr_mgt
import Security

// The part of BStoeq that runs as root. It can do one thing: hold the fans at a speed they are made for, and give them back.

// launchd starts the helper again after any other status than 0. That only makes sense while the fans may still be held.
func quit(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8)); exit(access(FanHelper.markPath, F_OK) == 0 ? EX_TEMPFAIL : 0)
}

let arguments = CommandLine.arguments
guard getuid() == 0 else { quit("This helper is started by launchd.") }
guard let smc = SMC() else { quit("The fans cannot be reached.") }
// The mark can come from another Mac, with a copied system; here there is nothing to give back. No answer is no proof of that.
if let count = smc.read("FNum")?.number { if count < 1 { unlink(FanHelper.markPath); quit("This Mac has no fans.") } }
else {
    let keys = smc.keys()
    if !keys.isEmpty, !keys.contains("FNum") { unlink(FanHelper.markPath); quit("This Mac knows nothing about fans.") }
}

var reader = ClimateReader(smc: smc, groups: [.performance, .efficiency, .gpu])
let controller = FanController(smc: smc, hottest: {
    // Made in a moment without answers it knows no sensors.
    if reader.sensors.isEmpty { reader = ClimateReader(smc: smc, groups: [.performance, .efficiency, .gpu]) }
    return reader.read().climate.strain
}, mark: { held in
    if held { FileManager.default.createFile(atPath: FanHelper.markPath, contents: nil) } else { unlink(FanHelper.markPath) }
})
let service = FanService(controller: controller)
if access(FanHelper.markPath, F_OK) == 0 { service.queue.sync { controller.recover() } }
guard !FanController.fans(smc).isEmpty else { quit("The fans do not answer.") }

var requirement: SecRequirement?
guard arguments.count == 3, arguments[1] == "--client", !arguments[2].isEmpty, SecRequirementCreateWithString(arguments[2] as CFString, [], &requirement) == errSecSuccess else {
    service.releaseNow(seconds: 10, sleeping: false); quit("The client is missing or cannot be checked.")
}

// Sleep: the fans go back before the Mac may sleep; the app asks for them again afterwards.
var powerPort: IONotificationPortRef?, powerNotifier = io_object_t(0), powerRoot = io_connect_t(0)
powerRoot = IORegisterForSystemPower(nil, &powerPort, { _, _, type, argument in
    // kIOMessageCanSystemSleep and kIOMessageSystemWillSleep
    if type == 0xe0000280 { service.releaseNow(seconds: 8, sleeping: true) }
    // kIOMessageSystemWillNotSleep and kIOMessageSystemHasPoweredOn
    if type == 0xe0000290 || type == 0xe0000300 { service.wake() }
    if type == 0xe0000280 || type == 0xe0000270 { IOAllowPowerChange(powerRoot, Int(bitPattern: argument)) }
}, &powerNotifier)
if let powerPort { IONotificationPortSetDispatchQueue(powerPort, DispatchQueue(label: "local.barlet.fanhelper.power")) }

var signals: [DispatchSourceSignal] = []
for number in [SIGTERM, SIGINT] {
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { service.releaseNow(seconds: 10, sleeping: false); exit(0) }
    source.resume(); signals.append(source)
}

let listener = NSXPCListener(machServiceName: FanHelper.label)
listener.setConnectionCodeSigningRequirement(arguments[2])
listener.delegate = service
service.onIdle = { exit(0) }
service.start()
listener.resume()
dispatchMain()
