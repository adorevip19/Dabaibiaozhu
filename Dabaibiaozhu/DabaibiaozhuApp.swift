//
//  DabaibiaozhuApp.swift
//  Dabaibiaozhu
//
//  Created by 田玉丰 on 2026/6/22.
//

import SwiftUI
import Combine

struct ShareImportOpenURLEvent: Equatable {
    let id = UUID()
    let url: URL
    let receivedAt = Date()
}

@MainActor
final class ShareImportOpenURLRouter: ObservableObject {
    @Published private(set) var latestEvent: ShareImportOpenURLEvent?

    func receive(_ url: URL) {
        let message = "scene onOpenURL received url=\(url.absoluteString)"
        NSLog("[DabaibiaozhuApp][ShareImport] %@", message)
        SharedImageImportStore.appendShareDebugLogLine("[APP] \(message)")
        latestEvent = ShareImportOpenURLEvent(url: url)
    }
}

@main
struct DabaibiaozhuApp: App {
    @StateObject private var openURLRouter = ShareImportOpenURLRouter()

    var body: some Scene {
        WindowGroup {
            ContentView(openURLRouter: openURLRouter)
                .onOpenURL { url in
                    openURLRouter.receive(url)
                }
        }
    }
}
