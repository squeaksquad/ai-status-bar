import AppKit
import AIStatusBarCore
import SwiftUI

/// Editable copy of one backend entry.
struct BackendDraft: Identifiable, Equatable {
    enum Source: String, CaseIterable, Identifiable {
        case url = "Direct URL"
        case opencode = "OpenCode provider"
        var id: String { rawValue }
    }

    let id = UUID()
    var backendID: String
    var name: String
    var shortName: String
    var source: Source
    var url: String
    var apiKey: String
    var opencodeConfig: String
    var opencodeProviderPath: String
    var opencodeProviderID: String
    var timeoutSeconds: Double?
    var retries: Int?

    init(_ config: BackendConfig) {
        backendID = config.id
        name = config.name
        shortName = config.shortName
        source = (config.url?.isEmpty == false || config.opencodeProviderPath?.isEmpty != false) ? .url : .opencode
        url = config.url ?? ""
        apiKey = config.apiKey ?? ""
        opencodeConfig = config.opencodeConfig ?? ""
        opencodeProviderPath = config.opencodeProviderPath ?? ""
        opencodeProviderID = config.opencodeProviderID ?? ""
        timeoutSeconds = config.timeoutSeconds
        retries = config.retries
    }

    static func blank() -> BackendDraft {
        BackendDraft(BackendConfig(id: "", name: "New Backend", shortName: "New", url: "http://127.0.0.1:8000/v1/models"))
    }

    /// Problem that prevents saving, or nil when valid.
    var validationError: String? {
        if name.trimmed.isEmpty { return "Name is required." }
        if shortName.trimmed.isEmpty { return "\(name.trimmed): short name is required." }
        switch source {
        case .url:
            guard let parsed = URL(string: url.trimmed), let scheme = parsed.scheme?.lowercased(),
                  ["http", "https"].contains(scheme), parsed.host?.isEmpty == false else {
                return "\(name.trimmed): URL must be an http(s) address such as http://192.168.1.50:8080/v1/models."
            }
        case .opencode:
            if opencodeProviderPath.trimmed.isEmpty {
                return "\(name.trimmed): OpenCode provider path is required (e.g. provider.omlx.options)."
            }
        }
        return nil
    }

    func toConfig(id: String) -> BackendConfig {
        let isURL = source == .url
        return BackendConfig(
            id: id,
            name: name.trimmed,
            shortName: shortName.trimmed,
            url: isURL ? url.trimmed : nil,
            apiKey: apiKey.trimmed.nilIfEmpty,
            opencodeConfig: isURL ? nil : opencodeConfig.trimmed.nilIfEmpty,
            opencodeProviderPath: isURL ? nil : opencodeProviderPath.trimmed,
            opencodeProviderID: opencodeProviderID.trimmed.nilIfEmpty,
            timeoutSeconds: timeoutSeconds,
            retries: retries
        )
    }
}

struct LabelDraft: Identifiable, Equatable {
    let id = UUID()
    var locality: String
    var label: String
    var compactLabel: String
}

@MainActor
final class SettingsModel: ObservableObject {
    @Published var backends: [BackendDraft] = []
    @Published var labels: [LabelDraft] = []
    @Published var selection: BackendDraft.ID?
    @Published var errorMessage: String?
    @Published var testResult: String?

    private var base = AppConfig()
    let configURL = AppConfig.resolvedConfigURL()
    var onSaved: (() -> Void)?

    func load() {
        base = AppConfig.load(configURL: configURL)
        backends = base.backends.map(BackendDraft.init)
        selection = backends.first?.id
        var localities = LocalityCounts.builtInOrder
        let custom = Set((base.localityLabels ?? [:]).keys).union((base.compactLocalityLabels ?? [:]).keys)
        localities += custom.filter { !localities.contains($0) && !$0.isEmpty }.sorted()
        labels = localities.map {
            LabelDraft(
                locality: $0,
                label: base.localityLabels?[$0] ?? "",
                compactLabel: base.compactLocalityLabels?[$0] ?? ""
            )
        }
        errorMessage = nil
        testResult = nil
    }

    func addBackend() {
        let draft = BackendDraft.blank()
        backends.append(draft)
        selection = draft.id
    }

    func removeSelected() {
        guard let selection, let index = backends.firstIndex(where: { $0.id == selection }) else { return }
        backends.remove(at: index)
        self.selection = backends.indices.contains(index) ? backends[index].id : backends.last?.id
    }

    func addLabel() {
        labels.append(LabelDraft(locality: "", label: "", compactLabel: ""))
    }

    func buildConfig() -> AppConfig? {
        if let problem = backends.lazy.compactMap(\.validationError).first {
            errorMessage = problem
            return nil
        }
        var usedIDs = Set<String>()
        let configs = backends.map { draft -> BackendConfig in
            var id = draft.backendID.trimmed.nilIfEmpty ?? Self.slug(draft.name)
            if usedIDs.contains(id) {
                var n = 2
                while usedIDs.contains("\(id)-\(n)") { n += 1 }
                id = "\(id)-\(n)"
            }
            usedIDs.insert(id)
            return draft.toConfig(id: id)
        }
        var full: [String: String] = [:]
        var compact: [String: String] = [:]
        for row in labels {
            let key = row.locality.trimmed
            guard !key.isEmpty else { continue }
            if let value = row.label.trimmed.nilIfEmpty { full[key] = value }
            if let value = row.compactLabel.trimmed.nilIfEmpty { compact[key] = value }
        }
        var config = base
        config.backends = configs
        config.localityLabels = full.isEmpty ? nil : full
        config.compactLocalityLabels = compact.isEmpty ? nil : compact
        return config
    }

    func save() -> Bool {
        guard let config = buildConfig() else { return false }
        do {
            try config.save(to: configURL)
            base = config
            errorMessage = nil
            onSaved?()
            return true
        } catch {
            errorMessage = "Couldn't write \(configURL.path): \(error.localizedDescription)"
            return false
        }
    }

    func testSelected() {
        guard let selection, let draft = backends.first(where: { $0.id == selection }) else { return }
        if let problem = draft.validationError {
            testResult = problem
            return
        }
        let config = draft.toConfig(id: draft.backendID.trimmed.nilIfEmpty ?? "test")
        let resolved = Probes.resolveBackendEndpoint(config)
        guard let target = resolved.modelsURL else {
            testResult = "Couldn't resolve a URL (check the OpenCode config path and provider path)."
            return
        }
        testResult = "Testing \(target)…"
        Task {
            let health = await Probes.probeBackends(configs: [config])
            let online = health.items.first?.online == true
            self.testResult = online ? "✓ Online: \(target)" : "✗ No response from \(target)"
        }
    }

    static func slug(_ name: String) -> String {
        let lowered = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let collapsed = String(lowered).split(separator: "-").joined(separator: "-")
        return collapsed.isEmpty ? "backend" : collapsed
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    var close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TabView {
                backendsTab.tabItem { Text("Backends") }
                labelsTab.tabItem { Text("Labels") }
            }
            if let error = model.errorMessage {
                Text(error).foregroundStyle(.red).font(.callout)
            }
            HStack {
                Link("Source on GitHub", destination: Updates.repositoryURL)
                Button("Open config.json") {
                    NSWorkspace.shared.activateFileViewerSelecting([model.configURL])
                }
                Text(model.configURL.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction)
                Button("Save") {
                    if model.save() { close() }
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(minWidth: 640, minHeight: 440)
    }

    private var backendsTab: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $model.selection) {
                    ForEach(model.backends) { draft in
                        VStack(alignment: .leading) {
                            Text(draft.name.isEmpty ? "Untitled" : draft.name)
                            Text(draft.shortName).font(.caption).foregroundStyle(.secondary)
                        }
                        .tag(draft.id)
                    }
                    .onMove { model.backends.move(fromOffsets: $0, toOffset: $1) }
                }
                HStack(spacing: 4) {
                    Button { model.addBackend() } label: { Image(systemName: "plus") }
                    Button { model.removeSelected() } label: { Image(systemName: "minus") }
                        .disabled(model.selection == nil)
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(minWidth: 170, maxWidth: 220)

            Group {
                if let index = model.backends.firstIndex(where: { $0.id == model.selection }) {
                    backendForm($model.backends[index])
                } else {
                    Text("Add a backend with +").foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 380)
        }
    }

    private func backendForm(_ draft: Binding<BackendDraft>) -> some View {
        Form {
            TextField("Name", text: draft.name)
            TextField("Short name", text: draft.shortName, prompt: Text("PC, Mac… shown in the menu bar"))
            Picker("Endpoint", selection: draft.source) {
                ForEach(BackendDraft.Source.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented)
            switch draft.wrappedValue.source {
            case .url:
                TextField("Models URL", text: draft.url, prompt: Text("http://192.168.1.50:8080/v1/models"))
                SecureField("API key", text: draft.apiKey, prompt: Text("optional · {env:VAR} or {file:~/path}"))
            case .opencode:
                TextField("OpenCode config", text: draft.opencodeConfig, prompt: Text("~/.config/opencode/opencode.json"))
                TextField("Provider path", text: draft.opencodeProviderPath, prompt: Text("provider.omlx.options"))
                SecureField("API key override", text: draft.apiKey, prompt: Text("optional; defaults to the provider's apiKey"))
            }
            TextField("Session provider ID", text: draft.opencodeProviderID, prompt: Text("optional; derived from provider path"))
            HStack {
                Button("Test Connection") { model.testSelected() }
                if let result = model.testResult {
                    Text(result).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.selection) { model.testResult = nil }
    }

    private var labelsTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Labels for the `locality` values in the worker log. Leave blank for the default.")
                .font(.callout).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text("Locality").bold()
                    Text("Label").bold()
                    Text("Compact menu bar").bold()
                }
                ForEach($model.labels) { $row in
                    GridRow {
                        if LocalityCounts.builtInOrder.contains(row.locality) {
                            Text(row.locality).font(.body.monospaced())
                        } else {
                            TextField("locality", text: $row.locality).font(.body.monospaced())
                        }
                        TextField("", text: $row.label,
                                  prompt: Text(Formatting.formatLocalityLabel(row.locality)))
                        TextField("", text: $row.compactLabel,
                                  prompt: Text(Formatting.formatCompactLocalityLabel(row.locality)))
                    }
                }
            }
            Button("Add Locality") { model.addLabel() }
            Spacer()
        }
        .padding(12)
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let model = SettingsModel()

    var onSaved: (() -> Void)? {
        get { model.onSaved }
        set { model.onSaved = newValue }
    }

    func show() {
        model.load()
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView(model: model) { [weak self] in
                self?.window?.close()
            })
            let window = NSWindow(contentViewController: hosting)
            window.title = "AI Status Bar Settings"
            window.styleMask = [.titled, .closable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 700, height: 480))
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
