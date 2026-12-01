import Foundation
import Testing

enum HookFixtures {
    static func data(_ name: String) throws -> Data {
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/Hooks")
        )
        return try Data(contentsOf: url)
    }
}
