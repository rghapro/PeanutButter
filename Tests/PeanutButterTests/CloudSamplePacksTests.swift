import Foundation
import Testing
@testable import PeanutButter

@Suite("Cloud Sample Packs (Pads, Clicks, Guides)")
struct CloudSamplePacksTests {

    @MainActor
    @Test
    func padSaveToCloudDownloadAndIndependentDelete() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PBPadCloudTests-\(UUID().uuidString)", isDirectory: true)
        let localDirA = root.appendingPathComponent("MacA_LocalPads", isDirectory: true)
        let localDirB = root.appendingPathComponent("MacB_LocalPads", isDirectory: true)
        let cloudDir = root.appendingPathComponent("CloudPads", isDirectory: true)
        let sourceFolder = root.appendingPathComponent("REVERENCE", isDirectory: true)
        try fm.createDirectory(at: sourceFolder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let v1Audio = Data(repeating: 0x11, count: 256)
        let v2Audio = Data(repeating: 0x33, count: 512)
        try v1Audio.write(to: sourceFolder.appendingPathComponent("C.wav"))

        let macA = PadLibraryManager(
            customPadsDirectoryOverride: localDirA,
            cloudPadsDirectoryOverride: cloudDir
        )

        // 1. Import always saves locally first
        let imported = try #require(macA.importPadPack(from: [sourceFolder]))
        #expect(imported.isDownloaded == true)
        #expect(imported.isCloud == false)
        #expect(fm.fileExists(atPath: localDirA.appendingPathComponent("REVERENCE/C.wav").path))
        #expect(!fm.fileExists(atPath: cloudDir.appendingPathComponent("REVERENCE").path))

        // 2. Save to Cloud copies without deleting local files and writes .pbpad.json
        let saved = try macA.savePackToCloud(id: imported.id).get()
        #expect(saved.id == imported.id)
        #expect(saved.isDownloaded == true)
        #expect(saved.isCloud == true)
        #expect(fm.fileExists(atPath: localDirA.appendingPathComponent("REVERENCE/C.wav").path))
        #expect(fm.fileExists(atPath: cloudDir.appendingPathComponent("REVERENCE/C.wav").path))
        #expect(fm.fileExists(atPath: cloudDir.appendingPathComponent("REVERENCE/.pbpad.json").path))
        #expect(macA.cloudOnlyPacks.isEmpty)

        // 3. Another Mac sees it in cloudOnlyPacks with the exact same pack ID
        let macB = PadLibraryManager(
            customPadsDirectoryOverride: localDirB,
            cloudPadsDirectoryOverride: cloudDir
        )
        #expect(!macB.availablePacks.contains(where: { $0.id == imported.id }))
        let cloudEntry = try #require(macB.cloudOnlyPacks.first(where: { $0.id == imported.id }))
        #expect(cloudEntry.isCloud == true)
        #expect(cloudEntry.isDownloaded == false)
        #expect(macB.resolvePack(for: imported.id)?.id == imported.id)

        // 4. Download on Mac B copies locally with matching ID and leaves Cloud intact
        let downloadedOnB = try macB.downloadCloudPack(id: imported.id).get()
        #expect(downloadedOnB.id == imported.id)
        #expect(downloadedOnB.isDownloaded == true)
        #expect(downloadedOnB.isCloud == true)
        #expect(macB.cloudOnlyPacks.isEmpty)
        #expect(fm.fileExists(atPath: localDirB.appendingPathComponent("REVERENCE/C.wav").path))
        #expect(fm.fileExists(atPath: cloudDir.appendingPathComponent("REVERENCE/C.wav").path))

        // 5. Update local copy on Mac A and re-save to Cloud
        try v2Audio.write(to: localDirA.appendingPathComponent("REVERENCE/C.wav"))
        _ = try macA.savePackToCloud(id: imported.id).get()
        let cloudUpdatedData = try Data(contentsOf: cloudDir.appendingPathComponent("REVERENCE/C.wav"))
        #expect(cloudUpdatedData == v2Audio)

        // 6. Local delete on Mac B removes only Mac B's local copy; Cloud remains downloadable
        macB.deletePack(id: imported.id)
        #expect(!fm.fileExists(atPath: localDirB.appendingPathComponent("REVERENCE").path))
        #expect(fm.fileExists(atPath: cloudDir.appendingPathComponent("REVERENCE/C.wav").path))
        #expect(macB.cloudOnlyPacks.contains(where: { $0.id == imported.id }))

        // 7. Remove from Cloud on Mac A removes ONLY Cloud copy; Mac A's local copy stays intact
        try macA.removePackFromCloud(id: imported.id).get()
        #expect(!fm.fileExists(atPath: cloudDir.appendingPathComponent("REVERENCE").path))
        #expect(fm.fileExists(atPath: localDirA.appendingPathComponent("REVERENCE/C.wav").path))
        let stillLocalOnA = try #require(macA.availablePacks.first(where: { $0.id == imported.id }))
        #expect(stillLocalOnA.isDownloaded == true)
        #expect(stillLocalOnA.isCloud == false)
    }

    @MainActor
    @Test
    func clickAndGuideSaveToCloudDownloadAndIndependentDelete() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("PBSampleCloudTests-\(UUID().uuidString)", isDirectory: true)
        let localRootA = root.appendingPathComponent("MacA_Local", isDirectory: true)
        let localRootB = root.appendingPathComponent("MacB_Local", isDirectory: true)
        let cloudRoot = root.appendingPathComponent("Cloud", isDirectory: true)
        try fm.createDirectory(at: localRootA, withIntermediateDirectories: true)
        try fm.createDirectory(at: localRootB, withIntermediateDirectories: true)
        try fm.createDirectory(at: cloudRoot, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let localPathA = localRootA.resolvingSymlinksInPath().standardizedFileURL.path
        let localPathB = localRootB.resolvingSymlinksInPath().standardizedFileURL.path
        let cloudPath = cloudRoot.resolvingSymlinksInPath().standardizedFileURL.path

        let macA = CustomSampleLibraryManager(
            isolatedRootDirectory: localRootA,
            isolatedCloudRootDirectory: cloudRoot
        )
        let macB = CustomSampleLibraryManager(
            isolatedRootDirectory: localRootB,
            isolatedCloudRootDirectory: cloudRoot
        )

        // Click pack: create locally -> Save to Cloud -> Mac B sees in cloudOnly -> Download -> Local delete keeps Cloud -> Remove from Cloud keeps Mac A local
        let clickLocal = macA.createCustomClickPack(name: "Studio Click")
        #expect(clickLocal.isDownloaded == true)
        #expect(clickLocal.isCloud == false)
        #expect(clickLocal.folderURL.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(localPathA))

        let clickSaved = try macA.saveClickPackToCloud(id: clickLocal.id).get()
        #expect(clickSaved.isDownloaded == true)
        #expect(clickSaved.isCloud == true)
        #expect(fm.fileExists(atPath: clickLocal.folderURL.appendingPathComponent("pack.json").path))
        #expect(fm.fileExists(atPath: cloudRoot.appendingPathComponent("ClickSamples/\(clickLocal.id)/pack.json").path))

        macB.refreshPacks()
        #expect(macB.cloudOnlyClickPacks.contains(where: { $0.id == clickLocal.id && !$0.isDownloaded && $0.isCloud }))
        let clickOnB = try macB.downloadCloudClickPack(id: clickLocal.id).get()
        #expect(clickOnB.id == clickLocal.id)
        #expect(clickOnB.isDownloaded == true)
        #expect(clickOnB.isCloud == true)
        #expect(clickOnB.folderURL.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(localPathB))
        #expect(macB.cloudOnlyClickPacks.isEmpty)

        macB.deleteClickPack(id: clickLocal.id)
        #expect(!fm.fileExists(atPath: clickOnB.folderURL.path))
        #expect(fm.fileExists(atPath: cloudRoot.appendingPathComponent("ClickSamples/\(clickLocal.id)/pack.json").path))
        #expect(macB.cloudOnlyClickPacks.contains(where: { $0.id == clickLocal.id }))

        try macA.removeClickPackFromCloud(id: clickLocal.id).get()
        #expect(!fm.fileExists(atPath: cloudRoot.appendingPathComponent("ClickSamples/\(clickLocal.id)").path))
        #expect(fm.fileExists(atPath: clickLocal.folderURL.appendingPathComponent("pack.json").path))
        #expect(macA.clickPack(forId: clickLocal.id)?.isCloud == false)

        // Guide pack: create locally -> add sample -> Save to Cloud -> Mac B sees in cloudOnly -> Download -> Local delete keeps Cloud -> Remove from Cloud keeps Mac A local
        let guideLocal = macA.createCustomGuidePack(name: "Worship Guide")
        let sampleSrc = root.appendingPathComponent("Chorus.wav")
        try Data(repeating: 0x22, count: 256).write(to: sampleSrc)
        #expect(macA.setGuidePhraseFile(packId: guideLocal.id, phrase: "Chorus", sourceURL: sampleSrc))

        let guideSaved = try macA.saveGuidePackToCloud(id: guideLocal.id).get()
        #expect(guideSaved.isDownloaded == true)
        #expect(guideSaved.isCloud == true)
        #expect(fm.fileExists(atPath: cloudRoot.appendingPathComponent("GuideSamples/\(guideLocal.id)/pack.json").path))

        macB.refreshPacks()
        #expect(macB.cloudOnlyGuidePacks.contains(where: { $0.id == guideLocal.id && !$0.isDownloaded && $0.isCloud }))
        let guideOnB = try macB.downloadCloudGuidePack(id: guideLocal.id).get()
        #expect(guideOnB.id == guideLocal.id)
        #expect(guideOnB.isDownloaded == true)
        #expect(guideOnB.isCloud == true)
        #expect(guideOnB.phraseCount == 1)
        #expect(guideOnB.folderURL.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(localPathB))
        #expect(macB.cloudOnlyGuidePacks.isEmpty)

        macB.deleteGuidePack(id: guideLocal.id)
        #expect(!fm.fileExists(atPath: guideOnB.folderURL.path))
        #expect(fm.fileExists(atPath: cloudRoot.appendingPathComponent("GuideSamples/\(guideLocal.id)/pack.json").path))
        #expect(macB.cloudOnlyGuidePacks.contains(where: { $0.id == guideLocal.id }))

        try macA.removeGuidePackFromCloud(id: guideLocal.id).get()
        #expect(!fm.fileExists(atPath: cloudRoot.appendingPathComponent("GuideSamples/\(guideLocal.id)").path))
        #expect(fm.fileExists(atPath: guideLocal.folderURL.appendingPathComponent("pack.json").path))
        #expect(macA.guidePack(forId: guideLocal.id)?.isCloud == false)
        _ = cloudPath
    }
}
