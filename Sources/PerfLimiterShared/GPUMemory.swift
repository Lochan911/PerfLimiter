// GPUMemory.swift — how much of the shared memory macOS lets the GPU use.
//
// `iogpu.wired_limit_mb` is an undocumented kernel setting: 0 = macOS decides (37.4 of 48 GB on the
// measured M4 Max). A higher value lets large AI models keep more of themselves on the GPU. It does
// not make memory faster: Apple fixes the memory clock. It is lost at every restart.
import Foundation
import Metal

public enum GPUMemory {
    static let name = "iogpu.wired_limit_mb"
    /// The current setting in MB (0 = macOS decides), nil when this macOS does not have it.
    public static var limitMB: Int? { sysctlInt(name) }
    public static func set(_ mb: Int) -> Bool {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0 else { return false }
        if size == 8 { var v = Int64(mb); return sysctlbyname(name, nil, nil, &v, 8) == 0 }
        var v = Int32(mb); return sysctlbyname(name, nil, nil, &v, 4) == 0
    }
    /// What the GPU may use right now, in MB, as Metal reports it.
    public static var budgetMB: Int { Int((MTLCreateSystemDefaultDevice()?.recommendedMaxWorkingSetSize ?? 0) / 1_048_576) }

    /// The most PerfLimiter offers: all memory except 8 GB, or 15 % where that is more, for macOS and
    /// apps. nil where that is not clearly more than macOS already allows (Macs with little memory).
    public static func offerMB(totalMB: Int, budgetMB: Int) -> Int? {
        let target = totalMB - max(8192, totalMB * 15 / 100)
        return budgetMB > 0 && target >= budgetMB + 1024 ? target : nil
    }
    /// The offer for this Mac, worked out once while macOS still decides.
    public static let offer: Int? = limitMB == 0 ? offerMB(totalMB: Int(ProcessInfo.processInfo.physicalMemory / 1_048_576), budgetMB: budgetMB) : nil
}
