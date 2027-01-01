import SwiftUI

extension Kind {
    var title: String {
        switch self {
        case .ghost: "Ghost files"
        case .worktree: "Old worktrees"
        case .deps: "Idle dependencies"
        case .cache: "Caches & installers"
        }
    }
    var about: String {
        switch self {
        case .ghost: "Deleted files that a running program still holds open. Stop the program to free the space."
        case .worktree: "Extra Git checkouts whose branch is already merged. The branch itself is kept."
        case .deps: "Packages in projects you haven't touched in \(Limits.idleDays) days. You can reinstall them any time."
        case .cache: "Files your apps and tools will download again when they need them."
        }
    }
    var empty: String {
        switch self {
        case .ghost: "No ghosts here"
        case .worktree: "No worktrees are ready to go"
        case .deps: "No idle packages are ready to go"
        case .cache: "Nothing worth cleaning"
        }
    }
    var color: Color {
        switch self {
        case .ghost: .purple
        case .worktree: .green
        case .deps: .orange
        case .cache: .blue
        }
    }
}

/// A round icon that is coloured when there is something to clean and grey when there isn't.
struct KindIcon: View {
    let kind: Kind
    let lit: Bool
    var size: CGFloat = 30

    var body: some View {
        ZStack {
            Circle().fill(lit ? AnyShapeStyle(kind.color.gradient) : AnyShapeStyle(.primary.opacity(0.1)))
            Group {
                switch kind {
                case .ghost: Ghost().fill(style: FillStyle(eoFill: true)).frame(width: size * 0.43, height: size * 0.5)
                case .worktree: Image(systemName: "arrow.triangle.branch")
                case .deps: Image(systemName: "shippingbox.fill")
                case .cache: Image(systemName: "sparkles")
                }
            }
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(lit ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct Ghost: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let radius = r.width / 2, foot = r.height * 0.14, step = r.width / 6
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + radius))
        p.addArc(center: CGPoint(x: r.midX, y: r.minY + radius), radius: radius, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        for i in 1...6 { p.addLine(to: CGPoint(x: r.maxX - step * CGFloat(i), y: i.isMultiple(of: 2) ? r.maxY : r.maxY - foot)) }
        p.closeSubpath()
        let eye = r.width * 0.2
        for x in [r.midX - r.width * 0.2, r.midX + r.width * 0.2] {
            p.addEllipse(in: CGRect(x: x - eye / 2, y: r.minY + radius - eye / 2, width: eye, height: eye * 1.25))
        }
        return p
    }
}

/// Disk use, with the part that could be cleaned picked out in colour.
struct DiskBar: View {
    let free: Int64, total: Int64, ready: Int64

    var body: some View {
        GeometryReader { g in
            let all = Double(max(total, 1)), width = g.size.width
            let used = width * Double(total - free) / all
            let slice = ready == 0 ? 0 : max(5, width * Double(ready) / all)
            ZStack(alignment: .leading) {
                Rectangle().fill(.primary.opacity(0.1))
                Rectangle().fill(.primary.opacity(0.38)).frame(width: max(0, used - slice - (slice > 0 ? 1.5 : 0)))
                Rectangle().fill(Color.accentColor).frame(width: slice).offset(x: max(0, used - slice))
            }
        }
        .frame(height: 7)
        .clipShape(Capsule())
        .accessibilityElement()
        .accessibilityLabel("Disk")
        .accessibilityValue("\(formatWholeGB(total - free)) used of \(formatWholeGB(total)), \(formatBytes(ready)) ready to clean")
    }
}

/// Highlights under the pointer and dims while pressed, like a row in Control Center.
struct RowButtonStyle: ButtonStyle {
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.primary.opacity(configuration.isPressed ? 0.14 : hovering && enabled ? 0.07 : 0)))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct IconButtonStyle: ButtonStyle {
    @State private var hovering = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            .frame(width: 24, height: 24)
            .background(Circle().fill(.primary.opacity(configuration.isPressed ? 0.16 : hovering ? 0.1 : 0.05)))
            .contentShape(Circle())
            .onHover { hovering = $0 }
    }
}
