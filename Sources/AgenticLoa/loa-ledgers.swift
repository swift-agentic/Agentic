import Loa

/// Ledgers by goal: later runs of the same goal reuse what earlier runs did and never
/// repeat a guarded call. The host installs one as a `CapabilityServices` service;
/// `loa_program_run` requires it. Kept for the life of the process; storage on disk comes
/// with goals (P3).
public actor LoaLedgers {
    private var ledgers: [String: Loa.Ledger] = [:]

    public init() {}

    public func ledger(for goal: String) -> Loa.Ledger {
        ledgers[goal] ?? .init()
    }

    public func store(_ ledger: Loa.Ledger, for goal: String) {
        ledgers[goal] = ledger
    }
}
