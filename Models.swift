import Foundation

enum ModelTask: String, CaseIterable {
    case all = "All uses", writing = "Writing", reasoning = "Reasoning", coding = "Coding"
    case vision = "Images", small = "Under 5 GB", search = "Document search"
}

struct ModelNote: Identifiable {
    let name: String
    let tag: String
    let sizeMB: Int
    let pulls: String
    let uses: [ModelTask]
    let strength: String
    let caution: String
    let example: String
    var id: String { tag }
    var source: URL { URL(string: "https://ollama.com/library/" + tag)! }
    var size: String {
        if sizeMB < 1000 { return "\(sizeMB) MB" }
        return String(format: "%g GB", Double(sizeMB) / 1000)
    }
    func matches(_ task: ModelTask, query: String) -> Bool {
        let match = task == .all || uses.contains(task) || (task == .small && sizeMB < 5000)
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return match && (term.isEmpty || [name, tag, strength, caution, example].contains { $0.localizedCaseInsensitiveContains(term) })
    }
    init(_ name: String, _ tag: String, _ sizeMB: Int, _ pulls: String, _ uses: [ModelTask],
         _ strength: String, _ caution: String, _ example: String) {
        self.name = name
        self.tag = tag
        self.sizeMB = sizeMB
        self.pulls = pulls
        self.uses = uses
        self.strength = strength
        self.caution = caution
        self.example = example
    }
    // Family pulls and a single local tag per family. Review the snapshot together.
    static let snapshot = "Dec 27, 2026"
    static let catalog: [ModelNote] = [
        .init("Llama 3.1", "llama3.1:8b", 4900, "122.2M", [.writing],
              "A versatile first model for drafting, summarizing and explaining text.",
              "Text only. It can fill gaps in your source with plausible details.",
              "Rewrite my support ticket for a customer. Keep all dates and error codes unchanged."),
        .init("Nomic Embed Text", "nomic-embed-text:latest", 274, "102M", [.search],
              "Turns passages into lists of numbers so an app can find text with a similar meaning.",
              "Cannot chat or summarize by itself. Select it in an app’s embedding settings and pair it with a chat model.",
              "Index a folder of manuals, then retrieve the section about replacing a filter."),
        .init("DeepSeek R1", "deepseek-r1:8b", 5200, "96.3M", [.reasoning, .coding],
              "Useful for comparing explanations and working through multi-step problems.",
              "This smaller version learned from a larger one. It may take longer to answer and still miss a logical error.",
              "Find the first step in my calculation where the units no longer match."),
        .init("Llama 3.2", "llama3.2:3b", 2000, "90.5M", [.writing],
              "Small download for quick rewrites, outlines and short summaries.",
              "This 3B version is text only. It can lose details when a request has many constraints.",
              "Turn these meeting notes into three action items and list any missing owners."),
        .init("Qwen 2.5", "qwen2.5:7b", 4700, "53.7M", [.writing, .coding],
              "Handles multilingual text and turning notes into structured records.",
              "The general model can miss subtle programming errors. Validate any generated data before importing it.",
              "Extract product names and quantities into a table. Leave unknown values blank."),
        .init("Qwen 3", "qwen3:8b", 5200, "49.5M", [.writing, .reasoning, .coding],
              "Can switch between short answers and deeper reasoning in compatible chat apps.",
              "Thinking mode can add delay to simple requests. This version does not read images.",
              "Compare two proposed project schedules and flag tasks with conflicting dates."),
        .init("Gemma 3", "gemma3:12b", 8200, "43M", [.vision, .writing],
              "Reads text and images together, including screenshots and diagrams.",
              "Small print and exact numbers can be misread. Your chat app must support image attachments.",
              "Describe the error in this screenshot and separate visible facts from guesses."),
        .init("Gemma 2", "gemma2:9b", 5400, "38.4M", [.writing],
              "Useful for short explanations, editing and condensing paragraphs.",
              "A shorter context window than many newer models makes long documents harder to handle.",
              "Explain this paragraph to a beginner and define the three most important words."),
        .init("Mistral", "mistral:7b", 4400, "34.6M", [.writing],
              "A compact option for classification, simple instructions and concise replies.",
              "Text only. Complex multi-step requests can require several passes.",
              "Group these help desk tickets by topic and flag uncertain matches."),
        .init("Gemma 4", "gemma4:26b", 16000, "32.5M", [.vision, .reasoning],
              "Combines image understanding and reasoning. Its mixture of experts uses a subset of the model for each token.",
              "The full set of weights still takes space. Long conversations and images add memory pressure.",
              "Compare these two network diagrams and list the connections that changed."),
        .init("Qwen 3.5", "qwen3.5:9b", 7600, "32M", [.vision, .writing, .reasoning, .coding],
              "Useful for combining visual details with a written explanation or code.",
              "Image processing and extended reasoning can be slower than a small text model.",
              "Compare my screenshot with these layout requirements and list visible differences."),
        .init("Llama 3", "llama3:8b", 4700, "26.2M", [.writing],
              "A familiar baseline for quick text conversations and simple drafting.",
              "Its shorter context can exclude earlier parts of long conversations. Try 3.1 for longer inputs.",
              "Give me three ways to open this email without changing the facts."),
        .init("Qwen 2.5 Coder", "qwen2.5-coder:7b", 4700, "25.7M", [.coding],
              "A compact code specialist for explaining functions and suggesting small fixes.",
              "Can assume dependencies or APIs you do not have. Test changes before using them.",
              "Explain this function, then write tests for empty input and duplicate values."),
        .init("GPT-OSS", "gpt-oss:20b", 14000, "17M", [.coding, .reasoning],
              "An open-weight reasoning model for planning, code review and structured decisions.",
              "Text only. Reasoning uses more tokens and needs a compatible app for tool calls.",
              "Compare these two backup plans. Which failure would each plan miss?"),
        .init("Qwen 3 Coder", "qwen3-coder:30b", 19000, "12.5M", [.coding],
              "Designed for coding across related files and planning multi-step edits.",
              "A larger download. It sees only the code you provide or allow a connected tool to read.",
              "Trace this bug through the three attached files and propose a minimal patch."),
        .init("Qwen 4", "qwen4:35b-a3b", 37000, "2.3M", [.coding, .vision, .reasoning],
              "A newer option for complex coding and tasks combining text with images.",
              "Heavy memory use. On a 48 GB Mac, the model alone can leave little headroom for long prompts and other apps.",
              "Compare these design screenshots to my SwiftUI code and outline the smallest set of changes.")
    ]
}
