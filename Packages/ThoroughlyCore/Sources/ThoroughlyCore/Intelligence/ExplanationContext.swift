import Foundation

/// Only host-owned categories cross the model boundary. Never inspect directory contents here.
struct ExplanationContext: Hashable, Sendable {
    enum Topic: String { case web, build, package, cache, preview }
    enum Quantity: String {
        case single, few, many
        init(_ count: Int) { self = count == 1 ? .single : count < 10 ? .few : .many }
    }
    enum Format: String { case images, scripts, stylesheets, fonts, modules, headers, statCaches }

    let topic: Topic
    var quantity: Quantity?
    var formats = Set<Format>()

    init(topic: Topic) { self.topic = topic }

    init(_ entry: Entry, children: [InspectedFile] = [], file: InspectedFile? = nil) {
        topic = switch entry.rule.payload {
        case .web: .web
        case .compiler: .build
        case .contentAddressed: .package
        case .cache: .cache
        }
        quantity = Quantity(file == nil ? entry.files : 1)
        guard topic == .web || topic == .build else { return }
        if let file {
            if let format = Self.format(file.url) { formats.insert(format) }
        } else if entry.independent {
            if let format = Self.format(entry.rule.url) { formats.insert(format) }
        } else if children.count == entry.files {
            for child in children {
                // Never extrapolate from just the recognizable subset of a folder.
                guard let format = Self.format(child.url) else { formats = []; return }
                formats.insert(format)
            }
        }
    }

    private static func format(_ url: URL) -> Format? {
        switch url.pathExtension.lowercased() {
        case "png", "jpg", "jpeg", "heic", "webp", "avif": .images
        case "js", "mjs": .scripts
        case "css": .stylesheets
        case "woff", "woff2": .fonts
        case "pcm", "swiftmodule": .modules
        case "pch": .headers
        case "sdkstatcache": .statCaches
        default: nil
        }
    }

    var metadata: String {
        var fields = ["category=" + topic.rawValue]
        if let quantity { fields.append("files=" + quantity.rawValue) }
        if !formats.isEmpty { fields.append("formats=" + formats.map(\.rawValue).sorted().joined(separator: ",")) }
        return fields.joined(separator: " ")
    }

    private var observed: [String] {
        formats.map { $0 == .statCaches ? "metadata caches" : $0.rawValue }.sorted()
    }

    /// Bind each role to the observed category. Only host-owned words enter the grammar.
    private var terms: (subject: String, affected: String, resources: String, action: String, recovery: String) {
        let noun = "(?:" + observed.joined(separator: "|") + ")"
        let list = noun + "(?:(?:, |,? and )\(noun)){\(max(0, observed.count - 1))}"
        switch topic {
        case .web:
            let resources = observed.isEmpty ? "(?:page |website |web )?resources" :
                "(?:website |web |page )?" + list
            return ("web cache", "pages", resources, "load", "download again|are reloaded|are downloaded again|are fetched again")
        case .build:
            let resource = observed.isEmpty ? "files" : "(?:files|" + list + ")"
            return ("build cache", "builds", "(?:generated |build |compiler )?" + resource, "finish", "are rebuilt|are regenerated")
        case .package:
            return ("package cache", "installations", "(?:package files|packages|files)", "finish", "are downloaded again")
        case .cache:
            return ("cache", "apps", "(?:data|resources|files)", "load", "are recreated|are reloaded")
        case .preview:
            return ("preview folder", "previews", "(?:project |rendered |file |cached )?previews", "load", "are rebuilt|are reloaded|are regenerated|are recreated")
        }
    }

    private var resourceName: String {
        switch topic {
        case .web:
            return observed.isEmpty ? "page resources" : observed.joined(separator: " and ")
        case .preview: return "previews"
        case .build: return observed.isEmpty ? "generated files" : observed.joined(separator: " and ")
        case .package: return "packages"
        case .cache: return "resources"
        }
    }

    /// Keep the actor singular so “them” can only refer to the named resources.
    private var reuse: (start: String, benefit: String, recovery: String) {
        switch topic {
        case .web: ("A page can reuse", "to load faster", "Downloading them again")
        case .build: ("A build can reuse", "to finish faster", "Rebuilding them")
        case .package: ("An installer can reuse", "for faster installation", "Downloading them again")
        case .cache: ("An app can reuse", "for quicker access", "Reloading them")
        case .preview: ("The app can reuse", "for faster display", "Regenerating them")
        }
    }

    var purposeGuide: String {
        """
        Start with "\(reuse.start) \(resourceName)" and end with "\(reuse.benefit)" without a comma.
        """
    }

    var impactGuide: String {
        """
        Start with "\(reuse.recovery)" and describe a possible delay such as "may take time".
        """
    }

    private enum Field { case purpose, impact(canReferBack: Bool) }

    /// AFM composes both sentences. Match whole clauses, including the action after “while”.
    private func pattern(_ field: Field) throws -> Regex<AnyRegexOutput> {
        let t = terms
        let subject = "(?:the |this |a )?\(t.subject)"
        let modal = "(?:the |these )?\(t.affected) (?:may|might|could|can)"
        let plural = topic == .cache ? "(?:resources|files)" : t.resources
        switch field {
        case .purpose:
            let qualifier = quantity == .few ? "(?:a few )?" : quantity == .many ? "(?:many )?" : ""
            let storage = "(?:locally )?(?:stores|holds|keeps|contains|caches|saves) \(qualifier)(?:local |temporary )?(?:copies of )?\(t.resources)(?: locally)?"
            let uses = topic == .preview ? "access|reuse|display" : topic == .package ? "access|reuse|installations" : "access|reuse|loading"
            let use = "for (?:(?:fast|quick|quicker|faster|future|repeated|easy|efficient|later) )?(?:\(uses)|retrieval|use)"
            let benefit = "to (?:help|let) \(t.affected) \(t.action) (?:faster|more quickly|quickly)"
            let alternative = "so (?:that )?(?:\(t.affected) can (?:reuse them|\(t.action) (?:faster|more quickly))|they can be (?:reused|accessed quickly))"
            let goal = "(?:\(use)(?: and \(use)| and reuse)?|\(benefit)|\(alternative)|to (?:speed up|improve) (?:loading|access|load times))"
            let passive = "(?:the |these )?\(t.resources) (?:are|can be) (?:locally )?(?:cached|stored|kept)(?: locally| in the \(t.subject))?"
            let main = "(?:\(subject) \(storage)|\(passive))"
            let reuseClause = "\(reuse.start.lowercased()) (?:cached |saved |local )?\(plural)"
            let advantage = "(?:\(reuse.benefit)|for (?:quick|quicker|fast|faster) (?:access|retrieval))"
            let active = "(?:\(reuseClause) \(advantage)|\(advantage), \(reuseClause))"
            return try Regex("(?:\(active)|\(main),? \(goal)|\(goal),? \(main))[.]?")
        case .impact(let canReferBack):
            let delay = "(?:take (?:a little |slightly )?longer|be slower|need more time|take more time)"
            let specific = "\(modal) (?:\(t.action) (?:more |slightly )?slowly|\(delay) to \(t.action))"
            let passive = topic == .web ? "need to be downloaded again|must be fetched again|" : ""
            let reason = "(?:while|as|when|if) (?:the |these |cached )?\(plural) (?:\(passive)\(t.recovery))"
            let loading = "loading (?:a |the )?(?:page|pages) (?:could|may|might) (?:take extra time|take longer)"
            let action = topic == .web ? "(?:\(specific)|\(loading))" : specific
            // A general slowdown needs an explicit, category-specific recovery clause.
            let main = "(?:\(action)|\(modal) \(delay))"
            let explicit = "\(action)|\(main),? \(reason)|\(reason),? \(main)"
            guard canReferBack else { return try Regex("(?:\(explicit))[.]?") }
            let cost = "take (?:(?:some |extra |more )?time|(?:a little )?longer)"
            let reference = "\(reuse.recovery.lowercased()) (?:may|might|could) \(cost)"
            return try Regex("(?:\(reference)|\(explicit))[.]?")
        }
    }

    var instructions: String {
        """
        Explain these files in plain English using only the supplied terms.
        Write one short sentence per field. End each with a period.
        Purpose: \(purposeGuide)
        Impact: \(impactGuide)
        Age is modification time only. Never infer last use, name an app or folder, give cleanup
        advice or claim safety. No numbers or markup.
        """
    }

    func validate(purpose: String, impact: String) throws -> String {
        func checked(_ value: String, _ field: Field) throws -> String {
            guard value.utf8.count <= 220, value.utf8.allSatisfy({ (32...126).contains($0) })
            else { throw InsightFailure.malformed }
            var text = value.trimmingCharacters(in: .whitespaces)
            // Repair only the two observed comma positions. Resource lists can contain commas.
            if case .purpose = field, text.lowercased().hasPrefix(reuse.start.lowercased() + " ") {
                if text.hasSuffix(".,") { text.removeLast() }
                let suffix = ", \(reuse.benefit)" + (text.hasSuffix(".") ? "." : "")
                if let benefit = text.range(of: suffix, options: [.caseInsensitive, .backwards, .anchored]) {
                    text.remove(at: benefit.lowerBound)
                }
            }
            let lower = text.lowercased()
            guard try lower.wholeMatch(of: pattern(field)) != nil else { throw InsightFailure.malformed }
            // The grammar fixes list length. Check membership without imposing prompt order.
            if observed.count > 1 {
                let nouns = lower.replacingOccurrences(of: "metadata caches", with: "statCaches")
                    .split { !$0.isLetter }.compactMap { Format(rawValue: String($0)) }
                guard nouns.isEmpty || (nouns.count == formats.count && Set(nouns) == formats)
                else { throw InsightFailure.malformed }
            }
            return text.hasSuffix(".") ? text : text + "."
        }
        let first = try checked(purpose, .purpose)
        // Only the validated active clause has this actor and one plural object, in either order.
        let canReferBack = first.lowercased().contains(reuse.start.lowercased() + " ")
        return try first + " " + checked(impact, .impact(canReferBack: canReferBack))
    }
}
