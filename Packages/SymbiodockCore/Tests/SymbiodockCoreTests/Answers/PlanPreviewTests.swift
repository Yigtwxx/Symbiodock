import Testing
@testable import SymbiodockCore

struct PlanPreviewTests {
    @Test func headingBecomesTheTitleAndMarkdownIsStripped() {
        let preview = PlanPreview(plan: """
            # Add retries to the **upload** client

            1. Wrap `upload()` in a retry loop
            2. Retry only on __timeouts__
            - Note it in the README
            > keep it small
            ---
            """)
        #expect(preview.title == "Add retries to the upload client")
        #expect(preview.lines == [
            "1. Wrap upload() in a retry loop",
            "2. Retry only on timeouts",
            "• Note it in the README",
            "keep it small",
        ])
    }

    @Test func withoutAHeadingTheFirstLineIsTheTitle() {
        let preview = PlanPreview(plan: "Create z\nthen check it")
        #expect(preview.title == "Create z")
        #expect(preview.lines == ["then check it"])
    }

    @Test func emptyPlanHasNoTitle() {
        let preview = PlanPreview(plan: "  \n\n")
        #expect(preview.title == nil)
        #expect(preview.lines.isEmpty)
    }

    @Test func linesAreCapped() {
        let plan = "# T\n" + (1...20).map { "\($0). step" }.joined(separator: "\n")
        #expect(PlanPreview(plan: plan, maxLines: 8).lines.count == 8)
    }
}
