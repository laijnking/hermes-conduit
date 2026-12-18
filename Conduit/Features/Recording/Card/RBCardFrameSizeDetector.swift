import Foundation

/// 帧长证据来源。顺序固定：已持久化 → 型号映射 → Mac 探针（包 2）→ 未知。
enum CardFrameSizeSource: String, Equatable {
    case sidecar
    case binding
    case model
    case probe
}

enum CardFrameSizeResult: Equatable {
    case known(frameSize: Int, source: CardFrameSizeSource, durationMs: Int)
    case ambiguous(candidates: [Int], durationMs: Int?)
    /// 本地判不出来，等 Mac 探针（包 2 才实现 8767；包 1 只保留等待态）。
    case pendingProbe(bytes: Int)

    var frameSize: Int? {
        if case .known(let size, _, _) = self { return size }
        return nil
    }

    var isPendingProbe: Bool {
        if case .pendingProbe = self { return true }
        if case .ambiguous = self { return true }
        return false
    }
}

/// 包 2 的 Mac 8767 探针协议注入点；包 1 不实现、不联网。
protocol CardFrameSizeProbing {
    /// 只把候选集合交给 Mac，返回「唯一通过」的帧长；无结论返回 nil。
    func probeFrameSize(raw: Data, candidates: [Int]) async throws -> Int?
}

enum CardFrameSizeDetector {
    /// A5 真机 fixture 证据：6 个 raw 全部 size%40==0、逐 40B 切包 20ms（D40）。
    /// CB08 是 A5 的蓝牙型号名（2026-11-24 真机 2h45m raw：19,899,240B % 40 == 0，
    /// 497,481 帧 × 20ms = 9,949,620ms，与卡片时长一致）。
    static let verifiedA5FrameSize = 40
    static let a5ModelHints = ["A5", "SL5A", "CB08"]

    /// 卡片时长的合理上限：超过 24 小时视为脏数据，不参与一致性判断。
    static let maxReasonableDurationMs = 86_400_000

    static func detect(
        byteCount: Int,
        durationMs: Int?,
        persistedFrameSize: Int?,
        modelName: String?,
        serial: String?
    ) -> CardFrameSizeResult {
        let duration = normalizedDuration(durationMs)

        // ① 已持久化（sidecar / stub / 绑定里记过的帧长）：只做整除与时长一致性校核。
        if let persisted = persistedFrameSize, persisted > 0 {
            guard byteCount % persisted == 0 else {
                return .ambiguous(candidates: [], durationMs: duration)
            }
            guard durationConsistent(
                byteCount: byteCount, frameSize: persisted, durationMs: duration
            ) else {
                return .ambiguous(candidates: [persisted], durationMs: duration)
            }
            return .known(frameSize: persisted, source: .sidecar, durationMs: duration ?? estimatedDuration(byteCount: byteCount, frameSize: persisted))
        }

        // ② 型号映射：只有 A5 有真机 fixture 证据，且必须整除 + 时长对得上才敢用。
        if isA5Model(modelName: modelName, serial: serial) {
            let candidate = verifiedA5FrameSize
            guard byteCount % candidate == 0 else {
                return .ambiguous(candidates: [], durationMs: duration)
            }
            guard durationConsistent(
                byteCount: byteCount, frameSize: candidate, durationMs: duration
            ) else {
                return .ambiguous(candidates: [candidate], durationMs: duration)
            }
            return .known(
                frameSize: candidate,
                source: .model,
                durationMs: duration ?? estimatedDuration(byteCount: byteCount, frameSize: candidate)
            )
        }

        // ③ 未知型号：绝不默认 40。
        return .pendingProbe(bytes: byteCount)
    }

    static func normalizedDuration(_ durationMs: Int?) -> Int? {
        guard let durationMs, durationMs > 0, durationMs <= maxReasonableDurationMs else { return nil }
        return durationMs
    }

    static func estimatedDuration(byteCount: Int, frameSize: Int) -> Int {
        guard frameSize > 0 else { return 0 }
        return byteCount / frameSize * 20
    }

    /// 时长与「字节数 / 帧长 × 20ms」一致（容差 max(2s, 5%)）。
    static func durationConsistent(byteCount: Int, frameSize: Int, durationMs: Int?) -> Bool {
        guard let durationMs else { return true }
        guard frameSize > 0 else { return false }
        let estimated = estimatedDuration(byteCount: byteCount, frameSize: frameSize)
        let tolerance = max(2_000, estimated / 20)
        return abs(estimated - durationMs) <= tolerance
    }

    static func isA5Model(modelName: String?, serial: String?) -> Bool {
        let model = (modelName ?? "").uppercased()
        let sn = (serial ?? "").uppercased()
        return a5ModelHints.contains { model.contains($0) || sn.hasPrefix($0) }
    }
}
