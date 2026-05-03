import Foundation
import XCTest
@testable import MacCleaner

final class ScannerFixture {
    enum Base {
        case root
        case home
        case temporary
    }

    let root: URL
    let homeDirectory: URL
    let temporaryDirectory: URL

    private let fileManager = FileManager.default

    init(testCase: XCTestCase) throws {
        root = FileManager.default.temporaryDirectory
            .appending(path: "MacCleanerTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        homeDirectory = root.appending(path: "Home", directoryHint: .isDirectory)
        temporaryDirectory = root.appending(path: "Temporary", directoryHint: .isDirectory)

        try fileManager.createDirectory(at: homeDirectory, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)

        testCase.addTeardownBlock { [root] in
            try? FileManager.default.removeItem(at: root)
        }
    }

    @discardableResult
    func directory(_ relativePath: String, under base: Base = .home) throws -> URL {
        let url = url(for: relativePath, under: base)
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @discardableResult
    func file(
        _ relativePath: String,
        under base: Base = .home,
        byteCount: Int,
        modifiedAt: Date
    ) throws -> URL {
        let url = url(for: relativePath, under: base)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)

        let data = Data(repeating: 0x5A, count: byteCount)
        try data.write(to: url, options: .atomic)
        try fileManager.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: url.path)
        return url
    }

    @discardableResult
    func symlink(_ relativePath: String, under base: Base = .home, pointingTo destination: URL) throws -> URL {
        let url = url(for: relativePath, under: base)
        try fileManager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: url, withDestinationURL: destination)
        return url
    }

    func allocatedSize(of url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [
            .totalFileAllocatedSizeKey,
            .fileAllocatedSizeKey
        ])

        return Int64(values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? 0)
    }

    func includedPathStrings(for item: ScanItem) -> Set<String> {
        let urls = item.includedPaths.isEmpty ? [item.path] : item.includedPaths.map(\.url)
        return Set(urls.map { $0.standardizedFileURL.path })
    }

    func item(in result: ScanResult, including url: URL) -> ScanItem? {
        let expectedPath = url.standardizedFileURL.path
        return result.items.first { item in
            includedPathStrings(for: item).contains(expectedPath)
        }
    }

    func containsItem(in result: ScanResult, including url: URL) -> Bool {
        item(in: result, including: url) != nil
    }

    private func url(for relativePath: String, under base: Base) -> URL {
        baseURL(for: base).appending(path: relativePath)
    }

    private func baseURL(for base: Base) -> URL {
        switch base {
        case .root:
            root
        case .home:
            homeDirectory
        case .temporary:
            temporaryDirectory
        }
    }
}
