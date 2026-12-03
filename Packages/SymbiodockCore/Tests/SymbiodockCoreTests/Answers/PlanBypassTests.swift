import Foundation
import Testing
@testable import SymbiodockCore

struct PlanBypassTests {
    private func json(_ text: String) -> Data { Data(text.utf8) }

    @Test func transcriptWithABypassMessageAllowsIt() {
        let tail = json(#"{"type":"user","permissionMode":"bypassPermissions"}"# + "\n" + #"{"type":"permission-mode","permissionMode":"plan"}"#)
        #expect(PlanBypass.isAllowed(transcriptTail: tail, settings: []))
    }

    @Test func defaultModeInSettingsAllowsIt() {
        let settings = json(#"{"permissions":{"defaultMode":"bypassPermissions"}}"#)
        #expect(PlanBypass.isAllowed(transcriptTail: nil, settings: [json("{}"), settings]))
    }

    @Test func disabledInAnySettingsWins() {
        let tail = json(#"{"permissionMode":"bypassPermissions"}"#)
        let off = json(#"{"permissions":{"disableBypassPermissionsMode":"disable"}}"#)
        #expect(!PlanBypass.isAllowed(transcriptTail: tail, settings: [off]))
    }

    @Test func nothingKnownMeansNo() {
        #expect(!PlanBypass.isAllowed(transcriptTail: nil, settings: []))
        #expect(!PlanBypass.isAllowed(transcriptTail: json(#"{"permissionMode":"plan"}"#), settings: [json("not json")]))
    }

    @Test func spacedJSONStillCounts() {
        let tail = json(#"{"permissionMode": "bypassPermissions"}"#)
        #expect(PlanBypass.isAllowed(transcriptTail: tail, settings: []))
    }
}
