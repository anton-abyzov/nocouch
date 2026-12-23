import ChiakiModels
import Foundation
import Testing

@Test func localControlIsOffByDefaultAndForSavedSettingsWithoutIt() throws {
    #expect(!ControlsConfiguration().localControl)
    var saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(ControlsConfiguration()))
        as? [String: Any] ?? [:]
    let removed = saved.removeValue(forKey: "localControl")
    #expect(removed as? Bool == false)
    let legacy = try JSONDecoder().decode(
        ControlsConfiguration.self,
        from: JSONSerialization.data(withJSONObject: saved)
    )
    #expect(!legacy.localControl)
    var enabled = ControlsConfiguration()
    enabled.localControl = true
    let decoded = try JSONDecoder().decode(ControlsConfiguration.self, from: JSONEncoder().encode(enabled))
    #expect(decoded.localControl)
}
