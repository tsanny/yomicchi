import Foundation
import IOKit

struct ProcessUsage {
    let taken: ContinuousClock.Instant
    let cpu: Duration
    let gpu: Duration?
    let memory: UInt64
    let neuralEngine: UInt64

    static func sample() -> Self {
        var times = rusage()
        getrusage(RUSAGE_SELF, &times)
        let cpu = [times.ru_utime, times.ru_stime].reduce(Duration.zero) {
            $0 + .seconds($1.tv_sec) + .microseconds($1.tv_usec)
        }
        var info = rusage_info_v6()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V6, $0)
            }
        }
        // Read last: this instant also starts Time to popup, and the registry read takes most of a millisecond.
        let gpu = gpuTime()
        return Self(taken: .now, cpu: cpu, gpu: gpu,
                    memory: info.ri_phys_footprint, neuralEngine: info.ri_neural_footprint)
    }

    /// CPU as a percent of one core, and GPU as a percent of wall time.
    func percent(since earlier: Self) -> (cpu: Double, gpu: Double?) {
        let wall = taken - earlier.taken
        var gpuPercent: Double?
        // The total drops when one of the process's GPU clients closes, so that interval has no value.
        if let gpu, let before = earlier.gpu, gpu >= before { gpuPercent = (gpu - before) / wall * 100 }
        return ((cpu - earlier.cpu) / wall * 100, gpuPercent)
    }
}

extension Double {
    var percentText: String { String(format: "%.1f%%", self) }
}

extension UInt64 {
    var megabytes: String { "\(self >> 20) MB" }
}

/// `AppUsage` is an undocumented registry key, so a macOS update can remove it. No key means no value, not zero.
private func gpuTime() -> Duration? {
    var accelerators = io_iterator_t()
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators)
            == KERN_SUCCESS else { return nil }
    defer { IOObjectRelease(accelerators) }
    var total: Duration?
    while case let accelerator = IOIteratorNext(accelerators), accelerator != 0 {
        defer { IOObjectRelease(accelerator) }
        var clients = io_iterator_t()
        guard IORegistryEntryGetChildIterator(accelerator, kIOServicePlane, &clients) == KERN_SUCCESS else { continue }
        defer { IOObjectRelease(clients) }
        while case let client = IOIteratorNext(clients), client != 0 {
            defer { IOObjectRelease(client) }
            let property = { (key: String) in
                IORegistryEntryCreateCFProperty(client, key as CFString, nil, 0)?.takeRetainedValue()
            }
            guard (property("IOUserClientCreator") as? String)?.hasPrefix("pid \(getpid()),") == true,
                  let queues = property("AppUsage") as? [[String: Any]] else { continue }
            for case let time as Int64 in queues.map({ $0["accumulatedGPUTime"] }) {
                total = (total ?? .zero) + .nanoseconds(time)
            }
        }
    }
    return total
}
