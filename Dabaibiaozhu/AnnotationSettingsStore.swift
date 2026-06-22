import SwiftUI
import UIKit

struct PersistedAnnotationSettings: Codable {
    var version: Int = 1
    var defaultStyle: String
    var defaultFontSize: Double
    var lineWidth: Double
    var arrowSize: Double
    var arrowHeadStyle: String
    var lineColor: PersistedColor
    var arrowColor: PersistedColor
    var textColor: PersistedColor
    var circleColor: PersistedColor
    var circleLineWidth: Double

    init(document: AnnotationDocument) {
        defaultStyle = document.defaultStyle.rawValue
        defaultFontSize = Double(document.defaultFontSize)
        lineWidth = Double(document.style.lineWidth)
        arrowSize = Double(document.style.arrowSize)
        arrowHeadStyle = document.style.arrowHeadStyle.rawValue
        lineColor = PersistedColor(document.style.lineColor)
        arrowColor = PersistedColor(document.style.arrowColor)
        textColor = PersistedColor(document.style.textColor)
        circleColor = PersistedColor(document.style.circleColor)
        circleLineWidth = Double(document.style.circleLineWidth)
    }
}

struct PersistedColor: Codable {
    var red: Double
    var green: Double
    var blue: Double
    var opacity: Double

    init(_ color: Color) {
        let uiColor = UIColor(color)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 1
        if uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha) {
            self.red = Double(red)
            self.green = Double(green)
            self.blue = Double(blue)
            opacity = Double(alpha)
        } else {
            self.red = 216 / 255
            self.green = 66 / 255
            self.blue = 58 / 255
            opacity = 1
        }
    }

    var color: Color {
        Color(red: red, green: green, blue: blue, opacity: opacity)
    }
}

enum AnnotationSettingsStore {
    private static let key = "annotationDefaults.v1"

    static func load() -> PersistedAnnotationSettings? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(PersistedAnnotationSettings.self, from: data)
    }

    static func save(document: AnnotationDocument) {
        let settings = PersistedAnnotationSettings(document: document)
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

extension AnnotationDocument {
    mutating func applyPersistedSettings(_ settings: PersistedAnnotationSettings) {
        defaultStyle = ArrowStyle(rawValue: settings.defaultStyle) ?? defaultStyle
        defaultFontSize = clamp(CGFloat(settings.defaultFontSize), AnnotationConstants.fontSizeMin, AnnotationConstants.fontSizeMax)
        style.lineWidth = clamp(CGFloat(settings.lineWidth), AnnotationConstants.lineWidthMin, AnnotationConstants.lineWidthMax)
        style.arrowSize = clamp(CGFloat(settings.arrowSize), AnnotationConstants.arrowSizeMin, AnnotationConstants.arrowSizeMax)
        style.arrowHeadStyle = ArrowHeadStyle(rawValue: settings.arrowHeadStyle) ?? style.arrowHeadStyle
        style.lineColor = settings.lineColor.color
        style.arrowColor = settings.arrowColor.color
        style.textColor = settings.textColor.color
        style.circleColor = settings.circleColor.color
        style.circleLineWidth = clamp(CGFloat(settings.circleLineWidth), AnnotationConstants.circleLineWidthMin, AnnotationConstants.circleLineWidthMax)
    }
}
