import Foundation
import LeafyCore

/// Namespace for the assistant's pure logic.
public enum LeafyAssistantKit {
    /// Maximum agent tool rounds per request (docs/MOBILE.md).
    public static let maxToolRounds = 6
    /// Overall working-time budget for one agent request, in seconds (time spent waiting for the
    /// person to confirm is not counted).
    public static let agentTimeout: TimeInterval = 60
}
