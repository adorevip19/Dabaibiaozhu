import Foundation
import UIKit

struct SharedImageImportReadResult {
    let status: String
    let image: UIImage?
    let fileURL: URL?
    let bytes: Int
    let errorDescription: String?
    let didDeleteFile: Bool
}

enum SharedImageImportStore {
    static let appGroupID = "group.co.appbrewery.Dabaibiaozhu"
    static let pendingFileName = "pending_share.png"
    private static let legacyPendingFileName = "pending-shared-image.jpg"
    private static let legacyImportFilePrefix = "shared-image-"
    private static let legacyImportFolderName = "SharedImports"
    private static let readableImageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif"]

    static var containerURL: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: appGroupID)
    }

    static var pendingImageURL: URL? {
        containerURL?.appendingPathComponent(pendingFileName)
    }

    static var hasPendingImage: Bool {
        guard let containerURL else { return false }
        return !candidatePendingImageURLs(in: containerURL).isEmpty
    }

    static func takePendingImage() -> UIImage? {
        takePendingImageWithDiagnostics().image
    }

    static func takePendingImageWithDiagnostics() -> SharedImageImportReadResult {
        guard let containerURL else {
            return SharedImageImportReadResult(
                status: "no-app-group-container",
                image: nil,
                fileURL: nil,
                bytes: 0,
                errorDescription: "App Group container is unavailable for \(appGroupID)",
                didDeleteFile: false
            )
        }

        guard let url = candidatePendingImageURLs(in: containerURL).first else {
            return SharedImageImportReadResult(
                status: "pending-file-not-found",
                image: nil,
                fileURL: containerURL.appendingPathComponent(pendingFileName),
                bytes: 0,
                errorDescription: nil,
                didDeleteFile: false
            )
        }

        do {
            let data = try Data(contentsOf: url)
            let image = UIImage(data: data)?.normalizedForAnnotation()
            let didDelete = removePendingFile(at: url)

            guard let image else {
                return SharedImageImportReadResult(
                    status: "image-decode-failed",
                    image: nil,
                    fileURL: url,
                    bytes: data.count,
                    errorDescription: "UIImage could not decode pending image data",
                    didDeleteFile: didDelete
                )
            }

            return SharedImageImportReadResult(
                status: "loaded",
                image: image,
                fileURL: url,
                bytes: data.count,
                errorDescription: nil,
                didDeleteFile: didDelete
            )
        } catch {
            let didDelete = removePendingFile(at: url)
            return SharedImageImportReadResult(
                status: "file-read-failed",
                image: nil,
                fileURL: url,
                bytes: 0,
                errorDescription: error.localizedDescription,
                didDeleteFile: didDelete
            )
        }
    }

    private static func candidatePendingImageURLs(in containerURL: URL) -> [URL] {
        var urls: [URL] = []

        let fixedURL = containerURL.appendingPathComponent(pendingFileName)
        if FileManager.default.fileExists(atPath: fixedURL.path) {
            urls.append(fixedURL)
        }

        let legacyFixedURL = containerURL.appendingPathComponent(legacyPendingFileName)
        if FileManager.default.fileExists(atPath: legacyFixedURL.path) {
            urls.append(legacyFixedURL)
        }

        if let rootURLs = try? FileManager.default.contentsOfDirectory(
            at: containerURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            urls.append(contentsOf: rootURLs
                .filter { url in
                    url.lastPathComponent.hasPrefix(legacyImportFilePrefix) &&
                        readableImageExtensions.contains(url.pathExtension.lowercased())
                }
                .sorted { left, right in
                    let leftDate = (try? left.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let rightDate = (try? right.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    if leftDate == rightDate {
                        return left.lastPathComponent < right.lastPathComponent
                    }
                    return leftDate < rightDate
                })
        }

        let legacyDirectory = containerURL.appendingPathComponent(legacyImportFolderName, isDirectory: true)
        guard let legacyURLs = try? FileManager.default.contentsOfDirectory(
            at: legacyDirectory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return urls
        }

        urls.append(contentsOf: legacyURLs
            .filter { url in
                url.lastPathComponent.hasPrefix(legacyImportFilePrefix) &&
                    readableImageExtensions.contains(url.pathExtension.lowercased())
            }
            .sorted { left, right in
                let leftDate = (try? left.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rightDate = (try? right.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if leftDate == rightDate {
                    return left.lastPathComponent < right.lastPathComponent
                }
                return leftDate < rightDate
            })

        return urls
    }

    @discardableResult
    private static func removePendingFile(at url: URL) -> Bool {
        do {
            try FileManager.default.removeItem(at: url)
            return true
        } catch {
            return false
        }
    }

    #if DEBUG
    @discardableResult
    static func debugWritePendingImage(_ image: UIImage, fileName: String? = nil) throws -> URL {
        guard let containerURL else {
            throw CocoaError(.fileNoSuchFile)
        }

        try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
        guard let data = image.normalizedForAnnotation().pngData() else {
            throw CocoaError(.fileWriteUnknown)
        }
        let destination = containerURL.appendingPathComponent(fileName ?? pendingFileName)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    static func debugRemoveAllPendingImages() {
        guard let containerURL else { return }
        for url in candidatePendingImageURLs(in: containerURL) {
            try? FileManager.default.removeItem(at: url)
        }
    }

    static func debugPendingImageCount() -> Int {
        guard let containerURL else { return 0 }
        return candidatePendingImageURLs(in: containerURL).count
    }
    #endif
}
