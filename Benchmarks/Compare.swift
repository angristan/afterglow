import AppKit

// Run once per app with sync already active. The benchmark draws its own
// window and reads process counters. It never captures frames or controls Hue.
struct Sample {
    let time: Double
    let cpu: Double
    let memory: Double

    init(pid: pid_t) {
        var usage = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &usage) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard result == 0 else {
            perror("proc_pid_rusage")
            exit(1)
        }
        var clock = mach_timebase_info_data_t()
        mach_timebase_info(&clock)
        time = CACurrentMediaTime()
        cpu = Double(usage.ri_user_time + usage.ri_system_time) * Double(clock.numer) / Double(clock.denom) / 1e9
        memory = Double(usage.ri_phys_footprint) / 1_048_576
    }

    func cpuPercent(since start: Sample) -> Double {
        100 * (cpu - start.cpu) / (time - start.time)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let args = CommandLine.arguments
guard args.count == 3, let pid = pid_t(args[1]), pid > 0, let display = UInt32(args[2]),
      let screen = NSScreen.screens.first(where: { $0.deviceDescription[.init("NSScreenNumber")] as? UInt32 == display }) else {
    print("Usage: swift Benchmarks/Compare.swift PID DISPLAY_ID")
    for screen in NSScreen.screens {
        print(screen.deviceDescription[.init("NSScreenNumber")] ?? "?", screen.localizedName)
    }
    exit(args.count == 1 ? 0 : 1)
}
_ = Sample(pid: pid)
let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
window.ignoresMouseEvents = true
window.level = .floating
window.hasShadow = false
let gradient = CAGradientLayer()
gradient.startPoint = CGPoint(x: 0, y: 0)
gradient.endPoint = CGPoint(x: 1, y: 1)
let palette = (0..<6).map { NSColor(hue: CGFloat($0) / 6, saturation: 0.85, brightness: 0.8, alpha: 1).cgColor }
let cycle = CAKeyframeAnimation(keyPath: "colors")
cycle.values = (0...6).map { offset in (0..<4).map { palette[($0 + offset) % 6] } }
cycle.duration = 10
cycle.repeatCount = .infinity
gradient.colors = Array(palette.prefix(4))
window.contentView?.layer = gradient
window.contentView?.wantsLayer = true
window.orderFrontRegardless()
gradient.add(cycle, forKey: "sweep")
CATransaction.flush()
let start = Date().addingTimeInterval(5)
RunLoop.main.run(until: start)
let first = Sample(pid: pid)
var previous = first
var footprints = [Double]()
for second in 1...30 {
    RunLoop.main.run(until: start.addingTimeInterval(Double(second)))
    let current = Sample(pid: pid)
    footprints.append(current.memory)
    if second.isMultiple(of: 10) {
        print(String(format: "Loop %d: %.2f%% CPU, %.1f MiB at end", second / 10, current.cpuPercent(since: previous), current.memory))
        previous = current
    }
}
window.orderOut(nil)
footprints.sort()
print(String(format: "%.2f s: %.2f%% CPU, %.1f MiB median physical footprint",
             previous.time - first.time, previous.cpuPercent(since: first), (footprints[14] + footprints[15]) / 2))
