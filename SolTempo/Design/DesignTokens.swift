import SwiftUI

/// Shared semantic design tokens for SolTempo UI. Extend these definitions
/// when a new shared value is needed; views do not inline replacement values.
enum DesignTokens {
    /// Standard corner radius for cards and panels.
    static let cornerRadius: CGFloat = 12
    /// Standard padding around screen content.
    static let padding: CGFloat = 16
    /// Vertical spacing between stacked content blocks.
    static let spacing: CGFloat = 12
    /// Typography for primary explanatory text.
    static let bodyFont: Font = .body
    /// Typography for section titles inside content.
    static let sectionTitleFont: Font = .headline
    /// Typography for auxiliary captions.
    static let captionFont: Font = .footnote
    /// Typography for addresses and other fixed-width values.
    static let monospacedValueFont: Font = .system(.footnote, design: .monospaced)
    /// Color for error and failure states.
    static let errorColor: Color = .red
    /// Color for success and confirmed states.
    static let successColor: Color = .green
    /// Color for the shield that hides secret-bearing content.
    static let shieldColor: Color = Color(white: 0.06)
    /// The data-source label for live Devnet observations.
    static let liveSourceLabel = "Live · Devnet"
    /// The data-source label for recorded replay sessions.
    static let replaySourceLabel = "Replay · recorded"
    /// The Devnet explorer transaction base for receipt links.
    static let devnetExplorerTransactionURL = "https://explorer.solana.com/tx/"
}
