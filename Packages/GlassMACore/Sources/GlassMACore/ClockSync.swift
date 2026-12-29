import Foundation

public struct ClockSample: Equatable, Sendable {
    public let offsetUs: Int64
    public let maxErrorUs: Int64
    public let clientTimeUs: Int64
}

/// NTP-style clock synchronizer for Sendspin microsecond timestamps.
///
/// Estimates `offsetUs = serverTimeUs - clientTimeUs` by selecting the lowest-RTT sample
/// from each probe burst and applying bounded smoothing to reject Wi-Fi jitter spikes.
public final class ClockSync: @unchecked Sendable {
    private let lock = NSLock()
    private let nowUsProvider: @Sendable () -> Int64
    private var burstSamples: [ClockSample] = []

    private var _isSynchronized: Bool = false
    private var _offsetUs: Int64 = 0
    private var _lastRttMs: Double = 0
    private var _outputDelayUs: Int64 = 0

    public init(nowUsProvider: @escaping @Sendable () -> Int64 = {
        Int64(DispatchTime.now().uptimeNanoseconds / 1_000)
    }) {
        self.nowUsProvider = nowUsProvider
    }

    public var isSynchronized: Bool {
        lock.withLock { _isSynchronized }
    }

    public var offsetUs: Int64 {
        lock.withLock { _offsetUs }
    }

    public var lastRttMs: Double {
        lock.withLock { _lastRttMs }
    }

    public var outputDelayUs: Int64 {
        get { lock.withLock { _outputDelayUs } }
        set { lock.withLock { _outputDelayUs = newValue } }
    }

    public func nowUs() -> Int64 {
        nowUsProvider()
    }

    public func reset() {
        lock.withLock {
            _isSynchronized = false
            _offsetUs = 0
            _lastRttMs = 0
            burstSamples.removeAll()
        }
    }

    public func recordProbe(t1: Int64, t2: Int64, t3: Int64, t4: Int64) {
        let rttUs = (t4 - t1) - (t3 - t2)
        let maxErrorUs = max(1, rttUs / 2)
        let measuredOffsetUs = ((t2 - t1) + (t3 - t4)) / 2
        lock.withLock {
            burstSamples.append(
                ClockSample(offsetUs: measuredOffsetUs, maxErrorUs: maxErrorUs, clientTimeUs: t4)
            )
        }
    }

    @discardableResult
    public func finalizeBurst() -> Bool {
        lock.withLock {
            guard let best = burstSamples.min(by: { $0.maxErrorUs < $1.maxErrorUs }) else {
                burstSamples.removeAll()
                return false
            }
            burstSamples.removeAll()

            let wasSynced = _isSynchronized
            _lastRttMs = Double(best.maxErrorUs * 2) / 1_000.0

            if !wasSynced {
                _offsetUs = best.offsetUs
                _isSynchronized = true
                return true
            }

            let delta = best.offsetUs - _offsetUs
            if abs(delta) > 250_000 {
                _offsetUs = best.offsetUs
            } else {
                _offsetUs += delta / 4
            }
            return false
        }
    }

    public func serverToClientPlayTimeUs(_ serverTimestampUs: Int64) -> Int64 {
        lock.withLock {
            serverTimestampUs - _offsetUs - _outputDelayUs
        }
    }

    public func clientToServerTimeUs(_ clientTimestampUs: Int64) -> Int64 {
        lock.withLock {
            clientTimestampUs + _offsetUs
        }
    }
}
