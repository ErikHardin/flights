import AppIntents
import SwiftUI
import WidgetKit

/// What the widget shows, laid out by the Worker (`widgetLayout` in
/// worker/index.js), so a change of layout needs no new build of the app. This
/// file only draws it. A new kind of element or button does need a build.
struct WidgetLayout: Codable {
    /// [page][part]: ‹ and › turn the page; a page with a lot on it has parts.
    let screens: [[LayoutNode]]
    var background: String?

    /// The nearest screen there is, since what's saved can outlive its searches.
    func screen(page: Int, part: Int) -> LayoutNode? {
        guard !screens.isEmpty else { return nil }
        let parts = screens[min(max(page, 0), screens.count - 1)]
        guard !parts.isEmpty else { return nil }
        return parts[min(max(part, 0), parts.count - 1)]
    }
}

/// One element. Everything but the type is optional, and what this build doesn't
/// know is left out.
struct LayoutNode: Codable {
    struct Tap: Codable {
        let page: Int
        let part: Int
        var refresh: Bool?
    }

    /// row, col, text, icon or box (a filled or empty space).
    let type: String

    // row, col
    var children: [LayoutNode]?
    var spacing: Double?
    /// How the children line up across the row or column: top, bottom, baseline,
    /// leading, trailing; else centered.
    var align: String?

    // text, icon
    var text: String?
    /// Shown after the text as a time of day, on the phone's clock.
    var time: Date?
    var symbol: String?
    var size: Double?
    var weight: String?
    var color: String?
    /// How far the text may shrink to fit, 0.8 for 80%.
    var shrink: Double?
    var lines: Int?

    // Any, applied in this order.
    /// top, leading, bottom, trailing
    var pad: [Double]?
    /// Keep the natural size: "h", "v" or "hv".
    var fixed: String?
    var width: Double?
    var height: Double?
    /// Take the room there is: "h", "v" or "hv".
    var grow: String?
    /// Where it sits in its own frame: leading, trailing, top, bottom; else centered.
    var at: String?
    var background: String?
    var radius: Double?
    /// The colour of a line along the top.
    var rule: String?

    var tap: Tap?
    var label: String?
    var hint: String?
    /// Left out of VoiceOver.
    var silent: Bool?
}

struct LayoutView: View {
    let node: LayoutNode
    let now: Date

    @ViewBuilder var body: some View {
        if let tap = node.tap {
            Button(intent: TurnPageIntent(page: tap.page, part: tap.part, refresh: tap.refresh ?? false)) {
                framed.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(Spoken(node: node))
        } else {
            framed.modifier(Spoken(node: node))
        }
    }

    private var framed: some View {
        let pad = (node.pad ?? []).map { CGFloat($0) }, wide = grows("h"), tall = grows("v")
        return content
            .padding(pad.count == 4 ? EdgeInsets(top: pad[0], leading: pad[1], bottom: pad[2], trailing: pad[3]) : EdgeInsets())
            .fixedSize(horizontal: node.fixed?.contains("h") ?? false, vertical: node.fixed?.contains("v") ?? false)
            .frame(width: node.width.map { CGFloat($0) }, height: node.height.map { CGFloat($0) }, alignment: place)
            .frame(minWidth: wide ? 0 : nil, maxWidth: wide ? .infinity : nil,
                   minHeight: tall ? 0 : nil, maxHeight: tall ? .infinity : nil, alignment: place)
            .background(Color(css: node.background) ?? .clear, in: RoundedRectangle(cornerRadius: CGFloat(node.radius ?? 0)))
            .overlay(alignment: .top) {
                if let rule = Color(css: node.rule) { rule.frame(height: 1) }
            }
    }

    @ViewBuilder private var content: some View {
        switch node.type {
        case "row":
            HStack(alignment: vertical, spacing: CGFloat(node.spacing ?? 0)) { children }
        case "col":
            VStack(alignment: horizontal, spacing: CGFloat(node.spacing ?? 0)) { children }
        case "text":
            Text((node.text ?? "") + (node.time.map { clock($0, now: now) } ?? ""))
                .font(font)
                .foregroundStyle(Color(css: node.color) ?? Palette.ink)
                .lineLimit(node.lines ?? 1)
                .minimumScaleFactor(CGFloat(node.shrink ?? 1))
        case "icon":
            Image(systemName: node.symbol ?? "")
                .font(font)
                .foregroundStyle(Color(css: node.color) ?? Palette.ink)
        case "box":
            Color.clear
        default:
            EmptyView()
        }
    }

    private var children: some View {
        let nodes = node.children ?? []
        return ForEach(nodes.indices, id: \.self) { LayoutView(node: nodes[$0], now: now) }
    }

    private func grows(_ way: String) -> Bool { node.grow?.contains(way) ?? false }

    private var font: Font {
        let weights: [String: Font.Weight] = ["medium": .medium, "semibold": .semibold, "bold": .bold]
        return .system(size: CGFloat(node.size ?? 11), weight: weights[node.weight ?? ""] ?? .regular)
    }

    private var vertical: VerticalAlignment {
        switch node.align ?? "" {
        case "top": return .top
        case "bottom": return .bottom
        case "baseline": return .firstTextBaseline
        default: return .center
        }
    }

    private var horizontal: HorizontalAlignment {
        switch node.align ?? "" {
        case "leading": return .leading
        case "trailing": return .trailing
        default: return .center
        }
    }

    private var place: Alignment {
        switch node.at ?? "" {
        case "leading": return .leading
        case "trailing": return .trailing
        case "top": return .top
        case "bottom": return .bottom
        default: return .center
        }
    }
}

/// What VoiceOver says, where the Worker gives it.
private struct Spoken: ViewModifier {
    let node: LayoutNode

    @ViewBuilder func body(content: Content) -> some View {
        if node.silent == true {
            content.accessibilityHidden(true)
        } else if let label = node.label, node.tap != nil {
            content.accessibilityLabel(label).accessibilityHint(node.hint ?? "")
        } else if let label = node.label {
            content.accessibilityElement(children: .ignore).accessibilityLabel(label)
        } else {
            content
        }
    }
}
