import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let appGroupID = "group.co.appbrewery.Dabaibiaozhu"
    private let pendingFileName = "pending_share.png"
    private let debugLogFileName = "share_debug.log"
    private let hostURL = URL(string: "dabaibiaozhu://open-editor")!
    private var didCompleteRequest = false
    private var didStartImport = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        log("viewDidLoad; waiting for viewDidAppear before import/open")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didStartImport else { return }
        didStartImport = true
        log("viewDidAppear; starting import")
        importFirstSharedImage()
    }

    private func importFirstSharedImage() {
        let providers = (extensionContext?.inputItems as? [NSExtensionItem])?
            .flatMap { $0.attachments ?? [] } ?? []

        log("input provider count=\(providers.count)")
        guard !providers.isEmpty else {
            log("no providers; not completing because host open was not attempted")
            return
        }

        loadFirstImage(from: providers, index: 0) { [weak self] image in
            guard let self else { return }

            guard let image else {
                self.log("no readable image found; not completing because host open was not attempted")
                return
            }

            do {
                let url = try self.writePendingImage(image)
                let bytes = ((try? Data(contentsOf: url))?.count) ?? 0
                self.log("wrote pending image path=\(url.path) bytes=\(bytes)")
                self.openHostThenComplete()
            } catch {
                self.log("failed to write pending image error=\(error.localizedDescription); not completing because host open was not attempted")
            }
        }
    }

    private func loadFirstImage(from providers: [NSItemProvider], index: Int, completion: @escaping (UIImage?) -> Void) {
        guard index < providers.count else {
            completion(nil)
            return
        }

        let provider = providers[index]
        log("reading provider index=\(index) identifiers=\(provider.registeredTypeIdentifiers.joined(separator: ","))")
        loadImage(from: provider) { [weak self] image in
            if let image {
                self?.log("provider index=\(index) produced image size=\(Int(image.size.width))x\(Int(image.size.height))")
                completion(image)
            } else {
                self?.log("provider index=\(index) did not produce image; trying next")
                self?.loadFirstImage(from: providers, index: index + 1, completion: completion)
            }
        }
    }

    private func loadImage(from provider: NSItemProvider, completion: @escaping (UIImage?) -> Void) {
        let imageIdentifiers = typeIdentifiers(for: provider, conformingTo: .image)
        let fileIdentifiers = uniqueIdentifiers(imageIdentifiers + [UTType.fileURL.identifier])
            .filter { provider.hasItemConformingToTypeIdentifier($0) }
        let dataIdentifiers = uniqueIdentifiers(imageIdentifiers + [UTType.data.identifier])
            .filter { provider.hasItemConformingToTypeIdentifier($0) }
        let itemIdentifiers = uniqueIdentifiers(
            provider.registeredTypeIdentifiers +
                [UTType.fileURL.identifier, UTType.url.identifier, UTType.data.identifier]
        ).filter { provider.hasItemConformingToTypeIdentifier($0) }

        loadImageFile(from: provider, identifiers: fileIdentifiers, index: 0) { [weak self] image in
            guard let self else {
                completion(nil)
                return
            }
            if let image {
                completion(image)
                return
            }

            self.loadUIImageObject(from: provider) { [weak self] image in
                guard let self else {
                    completion(nil)
                    return
                }
                if let image {
                    completion(image)
                    return
                }

                self.loadImageData(from: provider, identifiers: dataIdentifiers, index: 0) { [weak self] image in
                    guard let self else {
                        completion(nil)
                        return
                    }
                    if let image {
                        completion(image)
                        return
                    }

                    self.loadImageItem(from: provider, identifiers: itemIdentifiers, index: 0, completion: completion)
                }
            }
        }
    }

    private func typeIdentifiers(for provider: NSItemProvider, conformingTo type: UTType) -> [String] {
        var identifiers = provider.registeredTypeIdentifiers.filter { identifier in
            UTType(identifier)?.conforms(to: type) == true
        }

        if provider.hasItemConformingToTypeIdentifier(type.identifier),
           !identifiers.contains(type.identifier) {
            identifiers.append(type.identifier)
        }

        return uniqueIdentifiers(identifiers)
    }

    private func loadImageFile(
        from provider: NSItemProvider,
        identifiers: [String],
        index: Int,
        completion: @escaping (UIImage?) -> Void
    ) {
        guard index < identifiers.count else {
            completion(nil)
            return
        }

        let identifier = identifiers[index]
        provider.loadFileRepresentation(forTypeIdentifier: identifier) { [weak self] url, error in
            if let error {
                self?.log("loadFileRepresentation failed type=\(identifier) error=\(error.localizedDescription)")
            }

            var image: UIImage?
            if let url {
                image = self?.loadImage(from: url)
            }

            if let image {
                self?.log("loaded image via file representation type=\(identifier)")
                completion(image)
            } else {
                self?.loadImageFile(from: provider, identifiers: identifiers, index: index + 1, completion: completion)
            }
        }
    }

    private func loadUIImageObject(from provider: NSItemProvider, completion: @escaping (UIImage?) -> Void) {
        guard provider.canLoadObject(ofClass: UIImage.self) else {
            completion(nil)
            return
        }

        provider.loadObject(ofClass: UIImage.self) { [weak self] object, error in
            if let error {
                self?.log("loadObject UIImage failed error=\(error.localizedDescription)")
            }
            completion(object as? UIImage)
        }
    }

    private func loadImageData(
        from provider: NSItemProvider,
        identifiers: [String],
        index: Int,
        completion: @escaping (UIImage?) -> Void
    ) {
        guard index < identifiers.count else {
            completion(nil)
            return
        }

        let identifier = identifiers[index]
        provider.loadDataRepresentation(forTypeIdentifier: identifier) { [weak self] data, error in
            if let error {
                self?.log("loadDataRepresentation failed type=\(identifier) error=\(error.localizedDescription)")
            }

            if let data, let image = UIImage(data: data) {
                self?.log("loaded image via data representation type=\(identifier) bytes=\(data.count)")
                completion(image)
            } else {
                self?.loadImageData(from: provider, identifiers: identifiers, index: index + 1, completion: completion)
            }
        }
    }

    private func loadImageItem(
        from provider: NSItemProvider,
        identifiers: [String],
        index: Int,
        completion: @escaping (UIImage?) -> Void
    ) {
        guard index < identifiers.count else {
            completion(nil)
            return
        }

        let identifier = identifiers[index]
        provider.loadItem(forTypeIdentifier: identifier, options: nil) { [weak self] item, error in
            guard let self else {
                completion(nil)
                return
            }

            if let error {
                self.log("loadItem failed type=\(identifier) error=\(error.localizedDescription)")
            }

            if let image = self.image(fromLoadedItem: item) {
                self.log("loaded image via item type=\(identifier)")
                completion(image)
            } else {
                self.loadImageItem(from: provider, identifiers: identifiers, index: index + 1, completion: completion)
            }
        }
    }

    private func image(fromLoadedItem item: NSSecureCoding?) -> UIImage? {
        if let image = item as? UIImage {
            return image
        }

        if let data = item as? Data {
            return UIImage(data: data)
        }

        if let url = item as? URL {
            return loadImage(from: url)
        }

        if let url = item as? NSURL {
            return loadImage(from: url as URL)
        }

        return nil
    }

    private func loadImage(from url: URL) -> UIImage? {
        let didStartAccess = url.startAccessingSecurityScopedResource()
        defer {
            if didStartAccess {
                url.stopAccessingSecurityScopedResource()
            }
        }

        if let data = try? Data(contentsOf: url),
           let image = UIImage(data: data) {
            return image
        }
        return UIImage(contentsOfFile: url.path)
    }

    private func writePendingImage(_ image: UIImage) throws -> URL {
        guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID) else {
            log("App Group container unavailable id=\(appGroupID)")
            throw CocoaError(.fileNoSuchFile)
        }

        try FileManager.default.createDirectory(at: containerURL, withIntermediateDirectories: true)
        let normalized = image.normalizedForShareImport()
        guard let data = normalized.pngData() else {
            throw CocoaError(.fileWriteUnknown)
        }

        let destination = containerURL.appendingPathComponent(pendingFileName)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    private func openHostThenComplete() {
        DispatchQueue.main.async {
            self.openURLViaResponderChain(self.hostURL) { [weak self] success in
                guard let self else { return }
                self.log("open completion success=\(success) url=\(self.hostURL.absoluteString)")
                guard success else {
                    self.log("open completion returned false; not completing request")
                    return
                }
                self.completeExtensionAfterSuccessfulOpen()
            }
        }
    }

    private func completeExtensionAfterSuccessfulOpen() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, !self.didCompleteRequest else { return }
            self.didCompleteRequest = true
            self.log("completeRequest after successful open delay")
            self.extensionContext?.completeRequest(returningItems: nil, completionHandler: nil)
        }
    }

    private func openURLViaResponderChain(_ url: URL, completion: @escaping (Bool) -> Void) {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self

        while let current = responder {
            if current.responds(to: selector) {
                log("calling selector openURL:options:completionHandler:")
                typealias OpenURLCompletion = @convention(block) (Bool) -> Void
                typealias OpenURLIMP = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, OpenURLCompletion) -> Void
                let implementation = current.method(for: selector)
                let function = unsafeBitCast(implementation, to: OpenURLIMP.self)
                let completionBlock: OpenURLCompletion = { success in
                    DispatchQueue.main.async {
                        completion(success)
                    }
                }
                function(current, selector, url as NSURL, [:] as NSDictionary, completionBlock)
                return
            }
            responder = current.next
        }

        log("selector openURL:options:completionHandler: not found in responder chain")
        completion(false)
    }

    private func uniqueIdentifiers(_ identifiers: [String]) -> [String] {
        var seen = Set<String>()
        return identifiers.filter { seen.insert($0).inserted }
    }

    private func log(_ message: String) {
        let line = "[EXT] \(message)"
        NSLog("%@", line)
        appendDebugLogLine(line)
    }

    private func appendDebugLogLine(_ line: String) {
        guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupID),
              let data = "\(ISO8601DateFormatter().string(from: Date())) \(line)\n".data(using: .utf8) else {
            return
        }

        let url = containerURL.appendingPathComponent(debugLogFileName)
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                let handle = try FileHandle(forWritingTo: url)
                try handle.seekToEnd()
                try handle.write(contentsOf: data)
                try handle.close()
            } else {
                try data.write(to: url, options: .atomic)
            }
        } catch {
            NSLog("[EXT] failed to append share_debug.log: %@", error.localizedDescription)
        }
    }
}

private extension UIImage {
    func normalizedForShareImport() -> UIImage {
        guard imageOrientation != .up else { return self }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            draw(in: CGRect(origin: .zero, size: size))
        }
    }
}
