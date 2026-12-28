import SwiftUI
import AppKit

enum GuidePage: String, CaseIterable, Identifiable {
    case basics = "What is AI?"
    case glossary = "Key terms"
    case models = "Popular local models"
    var id: String { rawValue }
}

struct GuideButtons: View {
    @State private var page: GuidePage?
    var body: some View {
        HStack(spacing: 12) {
            Label("Learn", systemImage: "book.closed").foregroundStyle(.secondary)
            Spacer()
            Button { page = .basics } label: {
                Label("What is AI?", systemImage: "lightbulb")
            }
            Button { page = .models } label: {
                Label("Popular local models", systemImage: "square.stack.3d.up")
            }
        }
        .buttonStyle(.bordered)
        .sheet(item: $page) { selected in GuideWindow(page: selected) }
    }
}

struct GuideWindow: View {
    @Environment(\.dismiss) private var dismiss
    @State var page: GuidePage
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("Learn", systemImage: "book.fill").font(.headline).foregroundStyle(.indigo)
                Spacer()
                Picker("Guide", selection: $page) {
                    ForEach(GuidePage.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }.padding(16)
            Divider()
            switch page {
            case .basics: Basics { page = $0 }
            case .glossary: Glossary()
            case .models: ModelList()
            }
        }
        .frame(width: 670, height: min(580, (NSScreen.main?.visibleFrame.height ?? 720) - 120))
        .background(LinearGradient(colors: [.indigo.opacity(0.06), .teal.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}

private struct Basics: View {
    let navigate: (GuidePage) -> Void
    private func step(_ number: String, _ heading: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(number).font(.headline).foregroundStyle(.white).frame(width: 26, height: 26).background(Color.indigo, in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(heading).font(.headline)
                Text(text).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("What is AI?").font(.largeTitle.bold())
                Text("Artificial intelligence is software that performs tasks such as recognizing patterns, interpreting language and making predictions. A chat model learns patterns from examples during training and uses them to write a reply.")
                Text("What can it do?").font(.title2.bold())
                Text("Try simplifying a technical manual, comparing two drafts or explaining an error message. A model that understands images can also help interpret a screenshot.")
                VStack(alignment: .leading, spacing: 14) {
                    Text("Follow one request").font(.title3.bold())
                    Text("“Turn these class notes into five review questions. Use only my notes.”").font(.body.italic()).foregroundStyle(.secondary)
                    step("1", "Choose a model and an interface", "OllaPilot starts Ollama and helps you open a chat app. The same model can work in several different chat apps.")
                    step("2", "Send your prompt", "Paste the notes into the chat app and add the request above. The app sends the text to Ollama through an API, a way for programs to talk to each other.")
                    step("3", "Generate a reply", "Ollama runs the selected model on your Mac. The model uses the text it can see to predict a small piece of the answer, called a token. It repeats this until the reply is complete.")
                    step("4", "Check the result", "Your chat app displays the questions. Check that the notes actually contain the answers. A confident but invented detail is called a hallucination.")
                }.padding(18).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                Text("What stays on this Mac?").font(.headline)
                Text("A local model can work offline after download. A chat app can also use cloud providers, web search or other tools. Check the selected provider and enabled features before sharing private material.")
                HStack {
                    Button("Explore key terms") { navigate(.glossary) }
                    Button("Find a local model") { navigate(.models) }.buttonStyle(.borderedProminent)
                }
            }.lineSpacing(3).padding(22).textSelection(.enabled)
        }
    }
}

extension AITerm {
    static func search(_ query: String) -> [AITerm] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return all.filter { entry in
            term.isEmpty || [entry.name, entry.meaning, entry.example, entry.group].contains { $0.localizedCaseInsensitiveContains(term) }
        }
    }
}
private struct Glossary: View {
    @State private var query = ""
    var body: some View {
        let terms = AITerm.search(query)
        VStack(spacing: 0) {
            HStack {
                TextField("Find a term, such as RAG or tokens", text: $query).textFieldStyle(.roundedBorder)
                Text("\(terms.count) terms").foregroundStyle(.secondary)
                if !query.isEmpty { Button("Clear") { query = "" } }
            }.padding(16)
            if terms.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(terms) { term in
                            VStack(alignment: .leading, spacing: 7) {
                                HStack {
                                    Text(term.name).font(.headline)
                                    Spacer()
                                    Text(term.group).font(.caption).foregroundStyle(.secondary)
                                }
                                Text(term.meaning)
                                Text(term.example).foregroundStyle(.secondary).italic()
                            }.textSelection(.enabled).padding(14)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }.padding(.horizontal, 16).padding(.bottom, 16)
                }.id(query)
            }
        }
    }
}

private struct ModelList: View {
    @State private var task = ModelTask.all
    @State private var query = ""
    @State private var smallFirst = false
    private var matches: [ModelNote] {
        let results = ModelNote.catalog.filter { $0.matches(task, query: query) }
        return smallFirst ? results.sorted { $0.sizeMB < $1.sizeMB } : results
    }
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                TextField("Search models or tasks", text: $query).textFieldStyle(.roundedBorder)
                Picker("Use", selection: $task) {
                    ForEach(ModelTask.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().frame(width: 165)
                Picker("Order", selection: $smallFirst) {
                    Text("Most pulls").tag(false)
                    Text("Smallest first").tag(true)
                }.labelsHidden().frame(width: 140)
            }.padding(16)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text("\(matches.count) models").font(.headline)
                        Spacer()
                        Link("Ollama library ↗", destination: URL(string: "https://ollama.com/library")!)
                    }
                    Text("Selected families by total pulls on \(ModelNote.snapshot). Pulls include all variants and repeat downloads. Sizes refer to one local download per family, not the memory needed to run it.")
                        .font(.callout).foregroundStyle(.secondary)
                    Text("This Mac has \(ProcessInfo.processInfo.physicalMemory / 1_073_741_824) GB of memory. Leave room for macOS, other apps and the conversation. Longer prompts use more memory.")
                        .font(.callout).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.teal.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                    if matches.isEmpty {
                        Text("No models match these filters.")
                        Button("Show all models") { query = ""; task = .all }
                    }
                    ForEach(matches) { model in ModelRow(model: model) }
                }.padding(.horizontal, 16).padding(.bottom, 16)
            }.id(query + task.rawValue + String(smallFirst))
        }
    }
}
private struct ModelRow: View {
    let model: ModelNote
    @State private var copied = false
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(model.name).font(.title3.bold())
                Text(model.size).font(.callout.weight(.medium)).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(.indigo.opacity(0.12), in: Capsule())
                Spacer()
                Text(model.pulls + " family pulls").font(.caption).foregroundStyle(.secondary)
            }
            Text(model.uses.map { $0.rawValue }.joined(separator: "  ·  ")).font(.callout.bold()).foregroundStyle(.teal)
            Text(model.strength)
            Label(model.caution, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
            Text(model.example).italic().padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Text(model.tag).font(.callout.monospaced()).textSelection(.enabled)
                Button(copied ? "Copied" : "Copy tag") {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(model.tag, forType: .string)
                    Task { try? await Task.sleep(nanoseconds: 1_600_000_000); copied = false }
                }
                Spacer()
                Link("Model details ↗", destination: model.source)
            }
        }.padding(16).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}
