import Foundation

/// Compact OHLCV market/telemetry sample for dense GPU-instanced time-series visualization.
public struct OHLCVSample: Equatable, Sendable {
    public var timestamp: Double
    public var open: Double
    public var high: Double
    public var low: Double
    public var close: Double
    public var volume: Double

    public init(timestamp: Double, open: Double, high: Double, low: Double, close: Double, volume: Double) {
        self.timestamp = timestamp
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volume = volume
    }
}

/// Aggregated bucket produced by `SeriesDecimator` preserving exact `[low, high]` wick extremes.
public struct DecimatedBucket: Equatable, Sendable {
    public var startIndex: Int
    public var endIndex: Int
    public var centerIndex: Double
    public var timestamp: Double
    public var open: Double
    public var high: Double
    public var low: Double
    public var close: Double
    public var volumeSum: Double
    public var sampleCount: Int

    public init(
        startIndex: Int,
        endIndex: Int,
        centerIndex: Double,
        timestamp: Double,
        open: Double,
        high: Double,
        low: Double,
        close: Double,
        volumeSum: Double,
        sampleCount: Int
    ) {
        self.startIndex = startIndex
        self.endIndex = endIndex
        self.centerIndex = centerIndex
        self.timestamp = timestamp
        self.open = open
        self.high = high
        self.low = low
        self.close = close
        self.volumeSum = volumeSum
        self.sampleCount = sampleCount
    }
}

/// Zero-allocation, extreme-preserving min/max OHLCV series decimator (`O(visible)`).
///
/// Guarantees that zooming out over 100k–1M samples never aliases away wicks, spikes, or flash drops:
/// every output bucket retains `first.open`, exact `max(high)`, exact `min(low)`, `last.close`, and
/// exact `sum(volume)` across its source range.
public enum SeriesDecimator {
    /// Decimates `samples[visibleRange]` into at most `maxBuckets` buckets, reusing `out` storage.
    public static func decimateOHLCV(
        _ samples: [OHLCVSample],
        visibleRange rawRange: Range<Int>,
        maxBuckets: Int,
        into out: inout [DecimatedBucket]
    ) {
        out.removeAll(keepingCapacity: true)
        guard !samples.isEmpty, maxBuckets > 0 else { return }
        let lo = max(0, min(samples.count, rawRange.lowerBound))
        let hi = max(lo, min(samples.count, rawRange.upperBound))
        let count = hi - lo
        guard count > 0 else { return }

        if count <= maxBuckets {
            out.reserveCapacity(count)
            for i in lo..<hi {
                let s = samples[i]
                out.append(DecimatedBucket(
                    startIndex: i,
                    endIndex: i + 1,
                    centerIndex: Double(i) + 0.5,
                    timestamp: s.timestamp,
                    open: s.open,
                    high: s.high,
                    low: s.low,
                    close: s.close,
                    volumeSum: s.volume,
                    sampleCount: 1
                ))
            }
            return
        }

        let buckets = max(1, maxBuckets)
        out.reserveCapacity(buckets)
        let step = Double(count) / Double(buckets)
        for b in 0..<buckets {
            let bStart = lo + Int((Double(b) * step).rounded(.down))
            let bEndRaw = lo + Int((Double(b + 1) * step).rounded(.down))
            let bEnd = max(bStart + 1, min(hi, bEndRaw))
            guard bStart < bEnd else { continue }
            let first = samples[bStart]
            let last = samples[bEnd - 1]
            var hiVal = first.high
            var loVal = first.low
            var volSum = first.volume
            var idx = bStart + 1
            while idx < bEnd {
                let s = samples[idx]
                if s.high > hiVal { hiVal = s.high }
                if s.low < loVal { loVal = s.low }
                volSum += s.volume
                idx += 1
            }
            out.append(DecimatedBucket(
                startIndex: bStart,
                endIndex: bEnd,
                centerIndex: Double(bStart + bEnd) * 0.5,
                timestamp: last.timestamp,
                open: first.open,
                high: hiVal,
                low: loVal,
                close: last.close,
                volumeSum: volSum,
                sampleCount: bEnd - bStart
            ))
        }
    }

    /// Builds a coarse mip array by aggregating fixed blocks of `stride` samples (exact min/max/open/close/volume).
    public static func buildMipLevel(from samples: [OHLCVSample], stride: Int) -> [OHLCVSample] {
        guard !samples.isEmpty, stride > 1 else { return samples }
        let outCount = (samples.count + stride - 1) / stride
        var result: [OHLCVSample] = []
        result.reserveCapacity(outCount)
        var start = 0
        while start < samples.count {
            let end = min(samples.count, start + stride)
            let first = samples[start]
            let last = samples[end - 1]
            var hiVal = first.high
            var loVal = first.low
            var volSum = first.volume
            var i = start + 1
            while i < end {
                let s = samples[i]
                if s.high > hiVal { hiVal = s.high }
                if s.low < loVal { loVal = s.low }
                volSum += s.volume
                i += 1
            }
            result.append(OHLCVSample(
                timestamp: last.timestamp,
                open: first.open,
                high: hiVal,
                low: loVal,
                close: last.close,
                volume: volSum
            ))
            start = end
        }
        return result
    }
}
