import Foundation
import AnalogCore

/// 4fsc carrier phase in bounded cycles. PAL advances 1879/2500 of a
/// cycle per line; NTSC advances 1/2. Integer modular arithmetic keeps
/// long clips out of Float's large-angle range, including arbitrary seeks.
enum TVCableCarrierPhase {
    static func period(_ standard: TVStandard) -> UInt32 { standard == .pal ? 2500 : 2 }
    static func lineStep(_ standard: TVStandard) -> UInt32 { standard == .pal ? 1879 : 1 }

    static func frameUnits(_ frame: Int64, height: Int, standard: TVStandard) -> UInt32 {
        let period = Int64(period(standard))
        let reduced = (frame % period + period) % period
        return UInt32(reduced * (Int64(height) % period) * Int64(lineStep(standard)) % period)
    }

    static func activeCycles(_ standard: TVStandard) -> Double {
        (standard.subcarrierHz * standard.activeStart).truncatingRemainder(dividingBy: 1)
    }

    static func offset(frame: Int64, row: Int, height: Int, standard: TVStandard) -> Double {
        let period = Int64(period(standard))
        let units = (Int64(frameUnits(frame, height: height, standard: standard))
            + Int64(row) * Int64(lineStep(standard))) % period
        return 2 * .pi * (Double(units) / Double(period) + activeCycles(standard))
    }
}
