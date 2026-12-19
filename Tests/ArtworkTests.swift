import Testing
@testable import TokenSidebar

@MainActor @Test func bundledBrandArtworkLoads() {
    for provider in Provider.allCases {
        let artwork = Artwork.provider(provider)
        #expect(artwork != nil)
        #expect((artwork?.size.width ?? 0) > 0)
    }
    #expect(Artwork.menuBarImage?.isTemplate == true)
}
