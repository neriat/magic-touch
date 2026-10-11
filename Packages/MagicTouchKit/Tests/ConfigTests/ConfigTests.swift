import Testing

@testable import ConfigModel
@testable import ConfigStore

@Test func configModulesLink() {
    #expect(ConfigModelModule.moduleName == "ConfigModel")
    #expect(ConfigStoreModule.moduleName == "ConfigStore")
}
