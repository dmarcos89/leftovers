import SwiftUI

struct RootView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            page.id(model.screen).transition(PageSlide(model: model))
        }
        .frame(width: StatusPanel.size.width, height: StatusPanel.size.height)
        .clipped()
    }

    @ViewBuilder private var page: some View {
        switch model.screen {
        case .setup: SetupView(model: model)
        case .home: HomeView(model: model)
        case .review(let kind): ReviewView(model: model, kind: kind)
        case .confirm(let kind): ConfirmView(model: model, kind: kind)
        case .cleaning: CleaningView(model: model)
        case .result: ResultView(model: model)
        }
    }
}

/// Pages slide a short way and fade. With Reduce Motion on they only fade.
struct PageSlide: Transition {
    let model: AppModel
    func body(content: Content, phase: TransitionPhase) -> some View {
        content.modifier(Slide(model: model, phase: phase))
    }
    private struct Slide: ViewModifier {
        @ObservedObject var model: AppModel
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        let phase: TransitionPhase
        func body(content: Content) -> some View {
            let side: CGFloat = phase == .willAppear ? 1 : phase == .didDisappear ? -1 : 0
            content
                .offset(x: reduceMotion ? 0 : side * (model.movingForward ? 46 : -46))
                .opacity(phase.isIdentity ? 1 : 0)
        }
    }
}

/// The frame every page shares: a title, content that scrolls if it must, and buttons that stay put.
struct Page<Content: View, Footer: View>: View {
    var title: String
    var subtitle: String
    var kind: Kind? = nil
    var back: (() -> Void)? = nil
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if let back {
                    Button(action: back) { Image(systemName: "chevron.left") }
                        .buttonStyle(IconButtonStyle()).accessibilityLabel("Back")
                }
                Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if let kind { KindIcon(kind: kind, lit: true, size: 22) }
            }
            .frame(height: 24)
            Text(subtitle).font(.callout).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            ScrollView { content.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 12) }
                .scrollBounceBehavior(.basedOnSize)
                .overlay(alignment: .top) { Divider().opacity(0.6) }
                .overlay(alignment: .bottom) { Divider().opacity(0.6) }
                .padding(.top, 10)
            HStack(spacing: 8) { footer }.frame(minHeight: 24).padding(.top, 12)
        }
        .padding(16)
    }
}

struct HomeView: View {
    @ObservedObject var model: AppModel

    private var ready: String {
        if !model.everScanned { return model.isScanning ? "Looking for leftovers…" : "Scan to see what can go" }
        return model.readySize == 0 ? "Nothing to clean up" : "\(formatBytes(model.readySize)) ready to clean"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(formatWholeGB(model.free)).font(.system(size: 30, weight: .semibold, design: .rounded))
                    .monospacedDigit().contentTransition(.numericText())
                Text("free of \(formatWholeGB(model.total))").foregroundStyle(.secondary)
            }
            DiskBar(free: model.free, total: model.total, ready: model.readySize).padding(.top, 8)
            Text(ready).font(.callout).foregroundStyle(.secondary).contentTransition(.numericText()).padding(.top, 8)

            VStack(spacing: 2) { ForEach(Kind.allCases) { KindRow(model: model, kind: $0) } }
                .padding(.horizontal, -8).padding(.top, 12)
            Spacer(minLength: 0)
            if let version = model.update {
                Button { model.openUpdatePage() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.accentColor)
                        Text("Version \(version) is available")
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }.font(.callout)
                }
                .buttonStyle(RowButtonStyle()).padding(.horizontal, -8).padding(.bottom, 4)
                .help("Opens the download page").transition(.opacity)
            }
            footer
        }
        .padding(16)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let note = model.updateNote {
                Text(note)
            } else if let p = model.progress {
                ProgressView().controlSize(.small)
                Text(p).lineLimit(1).truncationMode(.middle)
            } else if model.everScanned {
                Text("Scanned \(model.result.finishedAt, format: .relative(presentation: .named))")
            } else {
                Text("Not scanned yet")
            }
            if !model.result.problems.isEmpty, !model.isScanning {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help(model.result.problems.joined(separator: "\n"))
                    .accessibilityLabel(model.result.problems.joined(separator: ". "))
            }
            Spacer(minLength: 4)
            Button { Task { await model.scan() } } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(IconButtonStyle()).disabled(model.isScanning).opacity(model.isScanning ? 0.4 : 1)
                .keyboardShortcut("r").help("Scan again").accessibilityLabel("Scan again")
            Menu {
                Button("Project folders…") { model.go(.setup) }
                Toggle("Open at login", isOn: Binding(get: { model.opensAtLogin }, set: model.setOpensAtLogin))
                Divider()
                Button("Check for updates…") { Task { await model.checkForUpdatesNow() } }
                Toggle("Check for updates daily", isOn: $model.checksForUpdates)
                Text("Version \(AppModel.version)")
                Divider()
                Button("Quit Leftovers") { NSApp.terminate(nil) }.keyboardShortcut("q")
            } label: { Image(systemName: "gearshape.fill") }
                .menuStyle(.button).buttonStyle(IconButtonStyle()).menuIndicator(.hidden).fixedSize()
                .overlay(alignment: .topTrailing) {
                    if model.update != nil { Circle().fill(Color.accentColor).frame(width: 7, height: 7).allowsHitTesting(false) }
                }
                .help("Settings").accessibilityLabel(model.update == nil ? "Settings" : "Settings, update available")
        }
        .font(.callout).foregroundStyle(.secondary)
    }
}

struct KindRow: View {
    @ObservedObject var model: AppModel
    let kind: Kind

    private var summary: String {
        if !model.everScanned { return model.isScanning ? "Scanning…" : "Not scanned yet" }
        let ready = model.cleanable(kind).count, kept = model.result.of(kind).count - ready
        if ready == 0 { return kept == 0 ? "All clear" : "None ready, \(kept) kept" }
        return "\(ready) ready" + (kept > 0 ? ", \(kept) kept" : "")
    }

    var body: some View {
        let size = model.size(kind)
        Button { model.open(kind) } label: {
            HStack(spacing: 10) {
                KindIcon(kind: kind, lit: size > 0)
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.title).fontWeight(.medium)
                    Text(summary).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if size > 0 { Text(formatBytes(size)).monospacedDigit().contentTransition(.numericText()) }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(RowButtonStyle())
        .disabled(!model.everScanned)
    }
}

struct ReviewView: View {
    @ObservedObject var model: AppModel
    let kind: Kind
    @State private var showKept = false

    var body: some View {
        let ready = model.cleanable(kind), kept = model.result.of(kind).filter { !$0.canClean }
        let all = Set(ready.map(\.id)), chosen = model.chosen
        Page(title: kind.title, subtitle: kind.about, kind: kind, back: { model.go(.home) }) {
            VStack(alignment: .leading, spacing: 10) {
                if ready.isEmpty { Text(kind.empty).foregroundStyle(.secondary) }
                ForEach(ready) { item in
                    Toggle(isOn: Binding(
                        get: { model.selected.contains(item.id) },
                        set: { if $0 { model.selected.insert(item.id) } else { model.selected.remove(item.id) } })) {
                            ItemLabel(item: item)
                        }
                        .toggleStyle(CheckStyle(color: kind.color))
                }
                if !kept.isEmpty {
                    Button { withAnimation(.snappy(duration: 0.2)) { showKept.toggle() } } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).rotationEffect(.degrees(showKept ? 90 : 0))
                            Text("\(kept.count) kept")
                            Spacer()
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(.secondary)
                    if showKept { ForEach(kept) { ItemLabel(item: $0).padding(.leading, 26) } }
                }
            }
        } footer: {
            if !ready.isEmpty {
                Button(model.selected == all ? "Select none" : "Select all") { model.selected = model.selected == all ? [] : all }
                    .buttonStyle(.link)
                Spacer()
                Button(label(chosen)) { model.go(.confirm(kind)) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty || model.isScanning)
                    .help(model.isScanning ? "You can clean when the scan finishes" : "")
            }
        }
    }

    private func label(_ chosen: [Leftover]) -> String {
        if kind == .ghost { return "Stop…" }
        return chosen.isEmpty ? "Delete…" : "Delete \(formatBytes(chosen.reduce(0) { $0 + $1.size }))…"
    }
}

struct CheckStyle: ToggleStyle {
    let color: Color
    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: configuration.isOn ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 16)).symbolRenderingMode(.palette)
                    .foregroundStyle(configuration.isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.tertiary),
                                     configuration.isOn ? AnyShapeStyle(color) : AnyShapeStyle(.tertiary))
                configuration.label
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

struct ItemLabel: View {
    let item: Leftover
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1).truncationMode(.middle)
                Text(item.blocked ?? item.detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Text(formatBytes(item.size)).monospacedDigit().foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity).help(item.path)
    }
}

struct ConfirmView: View {
    @ObservedObject var model: AppModel
    let kind: Kind

    var body: some View {
        let items = model.chosen, one = items.count == 1, it = one ? "it" : "them"
        let size = formatBytes(items.reduce(0) { $0 + $1.size })
        Page(title: kind == .ghost ? "Stop \(one ? items[0].title : "\(items.count) programs")?" : "Delete \(size)?",
             subtitle: kind == .ghost ? "Anything using \(it) will be cut off, and unsaved work in \(it) may be lost."
                : "These are deleted for good. They don't go to the Trash.",
             back: { model.go(.review(kind)) }) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind == .ghost ? "\(item.title) · \(formatBytes(item.size))" : item.title)
                        Text((item.path as NSString).abbreviatingWithTildeInPath).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let w = item.warning {
                            HStack(alignment: .firstTextBaseline, spacing: 4) {
                                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                                Text(w).fixedSize(horizontal: false, vertical: true)
                            }.font(.caption)
                        }
                    }
                }
            }
        } footer: {
            Spacer()
            Button("Cancel") { model.go(.review(kind)) }
            Button(kind == .ghost ? "Stop" : "Delete", role: .destructive) { Task { await model.clean() } }
                .buttonStyle(.borderedProminent).tint(.red).disabled(items.isEmpty)
        }
    }
}

struct CleaningView: View {
    @ObservedObject var model: AppModel
    var body: some View {
        VStack(spacing: 14) {
            ProgressView()
            Text(model.progress ?? "Cleaning").lineLimit(1).truncationMode(.middle)
                .foregroundStyle(.secondary).contentTransition(.opacity)
        }
        .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ResultView: View {
    @ObservedObject var model: AppModel
    @State private var landed = false

    var body: some View {
        let r = model.report, clean = r.cleaned > 0
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Image(systemName: clean ? "checkmark.circle.fill" : "minus.circle.fill")
                .font(.system(size: 44)).symbolRenderingMode(.hierarchical)
                .foregroundStyle(clean ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                .symbolEffect(.bounce, value: landed).accessibilityHidden(true)
            Text(clean ? formatBytes(r.gained) : "Nothing was cleaned")
                .font(.system(size: clean ? 30 : 17, weight: .semibold, design: .rounded)).monospacedDigit().padding(.top, 10)
            Text(clean ? "back on your Mac · \(formatWholeGB(model.free)) free now" : "\(formatWholeGB(model.free)) free").foregroundStyle(.secondary)
            if !r.stuck.isEmpty || !r.skipped.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(r.stuck) { Text("\($0.title) was asked to stop but is still running. Force it to quit only if you don't need what it's doing.") }
                        ForEach(Array(r.skipped.enumerated()), id: \.offset) { _, s in
                            Text("Left \(s.title) alone: \(s.reason.prefix(1).lowercased() + s.reason.dropFirst())").foregroundStyle(.secondary)
                        }
                    }
                    .font(.callout).frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 110).padding(.top, 16)
            }
            Spacer(minLength: 0)
            HStack {
                if !r.stuck.isEmpty { Button("Force quit", role: .destructive) { Task { await model.clean(force: true) } } }
                Spacer()
                Button("Done") { model.go(.home) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .onAppear { if clean { landed = true } }
    }
}

struct SetupView: View {
    @ObservedObject var model: AppModel
    @State private var folders: [String]
    @State private var picked: Set<String>

    init(model: AppModel) {
        self.model = model
        let suggested = AppModel.suggestedFolders(), saved = model.roots
        _folders = State(initialValue: saved + suggested.filter { !saved.contains($0) })
        _picked = State(initialValue: Set(saved.isEmpty ? suggested : saved))
    }

    var body: some View {
        Page(title: "Where are your projects?",
             subtitle: "Leftovers looks for old worktrees and packages in these folders only. Scanning never deletes anything.",
             back: model.roots.isEmpty ? nil : { model.go(.home) }) {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(folders, id: \.self) { f in
                    Toggle(isOn: Binding(
                        get: { picked.contains(f) },
                        set: { if $0 { picked.insert(f) } else { picked.remove(f) } })) {
                            Text((f as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 0)
                        }
                        .toggleStyle(CheckStyle(color: .accentColor))
                }
            }
        } footer: {
            Button("Add a folder…") {
                for f in model.pickFolder() { if !folders.contains(f) { folders.append(f) }; picked.insert(f) }
            }.buttonStyle(.link)
            Spacer()
            Button("Save and scan") { model.finishSetup(folders.filter(picked.contains)) }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(picked.isEmpty)
        }
    }
}
