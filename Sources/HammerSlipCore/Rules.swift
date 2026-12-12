import Foundation

/// The "Giveaways:" dropdown.
public enum GiveawayMode: String, CaseIterable, Codable, Identifiable {
    case always, never, first

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .always: return "Always Print"
        case .never: return "Never Print"
        case .first: return "Only if first label"
        }
    }
}

/// Who gets a label. Each paid order is decided exactly once, and either gets one label or
/// none, so no combination of settings can print two labels for one order.
///
/// - isGiveaway:      this order is a giveaway win
/// - alreadyLabeled:  this buyer already got a label earlier this session
/// - printEverySale:  "Print Every Sale" checkbox: every sale prints
/// - giveawayMode:    always: every giveaway prints, even for repeat buyers;
///                    never: giveaways never print;
///                    first: a giveaway prints only if it's the buyer's first label
public func shouldPrint(isGiveaway: Bool, alreadyLabeled: Bool, printEverySale: Bool,
                        giveawayMode: GiveawayMode) -> Bool {
    if isGiveaway {
        switch giveawayMode {
        case .always: return true
        case .never: return false
        case .first: return !alreadyLabeled
        }
    }
    if printEverySale { return true }
    return !alreadyLabeled
}
