import Foundation

/// Shared post-processing for LLM output. Both `MLXLLMService` and
/// `AppleFoundationLLMService` produce text that gets fed through the same
/// `<<<` / `>>>` wrapping protocol and the same `MODE:` assistant
/// marker convention — so the cleaning and parsing rules are engine-agnostic
/// and live here rather than on either concrete service.
enum LLMTextUtilities {
    /// Strips a model's private reasoning from a chat reply.
    ///
    /// Two shapes in the catalog, and `clean` only knew about one:
    ///
    /// - **Qwen 3.5** emits `<think>…</think>`. Handled by `clean`.
    /// - **Gemma 4 12B** emits `<|channel>thought … <channel|>` — a
    ///   channel-tagged reasoning span that `clean` passes straight through.
    ///   Measured in `scratch/tool-call-check`: the 12B prefixed *every*
    ///   post-tool answer with it, even with `enable_thinking: false`. Left in,
    ///   the chat window would show the model talking to itself above each
    ///   reply. (The E-series doesn't do this; only the 12B "unified" build.)
    ///
    /// Chat-only, not folded into `clean`, because the dictation passes send
    /// `enable_thinking: false` to templates that honour it and are validated
    /// by gates that would reject a reasoning leak anyway — whereas a chat
    /// reply is shown verbatim with nothing downstream to catch it.
    /// Strips reasoning spans and nothing else.
    ///
    /// Split out from `cleanChatReply` because it has to run on *partial*
    /// text, token by token, while a reply streams — and the rest of `clean`
    /// must not: it strips code fences and wrapping quotes, which on a
    /// half-arrived reply means tearing out an opening ``` before its closing
    /// one exists and watching the text flicker as it lands.
    ///
    /// Handles both shapes, terminated or not. An *unterminated* span is the
    /// important case here: mid-stream the model is still inside its
    /// reasoning, and showing it is precisely the bug — the user sees
    /// `<|channel>thought` appear in the transcript before the answer does.
    static func stripReasoningSpans(_ raw: String) -> String {
        var s = raw

        while let open = s.range(of: "<|channel>"),
              let close = s.range(of: "<channel|>", range: open.upperBound..<s.endIndex) {
            s.removeSubrange(open.lowerBound..<close.upperBound)
        }
        if let open = s.range(of: "<|channel>") {
            s = String(s[..<open.lowerBound])
        }
        if let close = s.range(of: "<channel|>", options: .backwards) {
            s = String(s[close.upperBound...])
        }

        if let thinkEnd = s.range(of: "</think>", options: .backwards) {
            s = String(s[thinkEnd.upperBound...])
        } else if let thinkStart = s.range(of: "<think>") {
            s = String(s[..<thinkStart.lowerBound])
        }

        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func cleanChatReply(_ raw: String) -> String {
        var s = raw

        s = stripReasoningSpans(s)
        return clean(s)
    }

    /// Vision control tokens a multimodal model can sample in the middle of
    /// ordinary text.
    ///
    /// These are real entries in the vocabulary, not text the model invented, so
    /// nothing stops it reaching for one and nothing downstream recognises it.
    /// Seen in the wild: Gemma 4 12B dropped its *end-of-image* token into the
    /// middle of a French sentence — `"Bonjour, je vous<image|>contacte…"` — in a
    /// conversation with no image in it at all.
    ///
    /// Taken from the tokenizer configs of the models in the catalogue:
    ///
    ///     Gemma 4   boi `<|image>`  eoi `<image|>`  image `<|image|>`
    ///     Qwen 3.5  `<|image_pad|>` `<|vision_start|>` `<|vision_end|>`
    ///
    /// Listed rather than read from the tokenizer because this has to work on
    /// the text *after* decoding, where the token is just a string, and because
    /// a model whose markers we don't know about should still lose the ones we
    /// do. Harmless on text that never contained them.
    static let modelMarkers = [
        "<|image|>", "<|image>", "<image|>",
        "<start_of_image>", "<end_of_image>",
        "<|image_pad|>", "<|vision_start|>", "<|vision_end|>",
    ]

    /// Removes those markers. Applied to model output only — never to what the
    /// user typed, which is theirs to write however they like.
    static func stripModelMarkers(_ raw: String) -> String {
        guard raw.contains("<") else { return raw }
        var s = raw
        for marker in modelMarkers where s.contains(marker) {
            s = s.replacingOccurrences(of: marker, with: "")
        }
        return s
    }

    /// Strips wrapping artifacts the model occasionally emits — echoed
    /// `<<<...>>>` blocks, `Output:` labels, markdown code fences, surrounding
    /// quotes. Idempotent and safe to call on already-clean text.
    static func clean(_ raw: String) -> String {
        var s = stripModelMarkers(raw).trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip a reasoning block. Hybrid reasoning models (Qwen 3.5 and
        // successors) emit `<think>…</think>` ahead of the actual answer. We
        // already suppress it at the source — `chatTemplateContext` sends
        // `enable_thinking: false`, which makes the chat template prefill an
        // empty think block — but that only works for templates that honour the
        // flag. A future catalog addition whose template ignores it would
        // otherwise paste the model's private reasoning into the user's
        // document, so drop anything up to and including the last closing tag.
        // Matching on the closing tag alone covers both shapes: a complete
        // block, and a stray `</think>` left over from a prefilled opener.
        if let thinkEnd = s.range(of: "</think>", options: .backwards) {
            s = String(s[thinkEnd.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Strip a leading echoed block like `<<<\n...\n>>>` (possibly with surrounding lines).
        if s.hasPrefix("<<<"), let endRange = s.range(of: ">>>") {
            s = String(s[endRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // Backstop: the model occasionally echoes a stray `<<<` or `>>>` mid- or
        // end-of-output that the prefix strip above missed. These are never
        // legitimate transcript content, so remove them unconditionally and
        // tidy up any whitespace they leave behind.
        s = s.replacingOccurrences(of: "<<<", with: "")
        s = s.replacingOccurrences(of: ">>>", with: "")
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)

        // Strip a leading "Output:" / "OUTPUT:" / "Formatted:" label.
        for label in ["Output:", "OUTPUT:", "output:", "Formatted:", "FORMATTED:"] {
            if s.hasPrefix(label) {
                s = String(s.dropFirst(label.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        // Strip a markdown code-fence wrapper if the model decided to wrap the output.
        if s.hasPrefix("```"), let firstNL = s.firstIndex(of: "\n") {
            let body = String(s[s.index(after: firstNL)...])
            if body.hasSuffix("```") {
                s = String(body.dropLast(3)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // Strip a single pair of wrapping quotes/backticks.
        if s.count >= 2 {
            let first = s.first!, last = s.last!
            if (first == "\"" && last == "\"") || (first == "'" && last == "'") || (first == "`" && last == "`") {
                s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
            }
        }
        return s
    }

    /// The first-line marker for a reply already given, for replaying earlier
    /// turns in the words the prompt uses.
    static func assistantMarker(_ mode: AssistantMode, hasSelection: Bool) -> String {
        switch mode {
        case .replace: return hasSelection ? "MODE: REWRITE" : "MODE: INSERT"
        case .draft: return hasSelection ? "MODE: REPLY" : "MODE: ANSWER"
        }
    }

    /// Pulls the `MODE:` first-line marker the assistant prompt asks the model
    /// to emit and returns the body. Dictator's prompt has the model name the
    /// job (REWRITE and INSERT paste; REPLY, SUMMARY and ANSWER only copy),
    /// because small models judge that far better than "paste or copy?".
    /// REPLACE/DRAFT is the older pair, still used by Meetings' prompt and by
    /// prompts people wrote themselves. Falls back to `.draft`
    /// (the safer default — clipboard-only, non-destructive) if the marker is
    /// missing or unrecognised.
    static func parseAssistant(_ raw: String) -> AssistantResult {
        let cleaned = clean(raw)
        // Look for `MODE: X` at the start of any of the first few lines — small models
        // sometimes wrap the response in extra blank lines or quotes before the marker.
        let lines = cleaned.split(separator: "\n", omittingEmptySubsequences: false)
        for (idx, line) in lines.prefix(3).enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let upper = trimmed.uppercased()
            if upper.hasPrefix("MODE:") {
                let suffix = upper.dropFirst("MODE:".count).trimmingCharacters(in: .whitespaces)
                let mode: AssistantMode
                if ["REPLACE", "REWRITE", "INSERT"].contains(where: suffix.hasPrefix) { mode = .replace }
                else { mode = .draft }
                let bodyLines = lines.dropFirst(idx + 1)
                let body = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                let split = extractRemember(from: stripAssistantPreamble(body))
                return AssistantResult(mode: mode, text: split.text, remember: split.remember)
            }
        }
        let split = extractRemember(from: stripAssistantPreamble(cleaned))
        return AssistantResult(mode: .draft, text: split.text, remember: split.remember)
    }

    /// Longest fact we'll accept off a `REMEMBER:` line. Beyond this the model
    /// isn't recording a preference, it's summarising the task — which is
    /// exactly what the prompt tells it not to do — so the line is dropped.
    static let maxRememberLength = 240

    /// Pulls a trailing `REMEMBER: <fact>` line off the assistant's output.
    ///
    /// The line is always stripped from the deliverable when it's recognised —
    /// it's protocol, never content, and pasting it into the user's document
    /// would be worse than losing the memory. Over-long lines are still
    /// stripped but the fact is discarded.
    ///
    /// Only fires when there's content left afterwards: an output that is
    /// *nothing but* a REMEMBER line is a malformed turn, and returning an
    /// empty deliverable turns it into a confusing "assistant returned no
    /// output" rather than something the user can see and react to.
    static func extractRemember(from text: String) -> (text: String, remember: String?) {
        var lines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let idx = lines.lastIndex(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
        else { return (text, nil) }

        // Tolerate the markdown decoration small models sprinkle on labels.
        let line = lines[idx].trimmingCharacters(in: .whitespaces)
        let bare = line.trimmingCharacters(in: CharacterSet(charactersIn: "-*•#> \t"))
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespaces)
        guard bare.uppercased().hasPrefix("REMEMBER:") else { return (text, nil) }

        lines.removeSubrange(idx...)
        let remaining = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !remaining.isEmpty else { return (text, nil) }

        let fact = String(bare.dropFirst("REMEMBER:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !fact.isEmpty, fact.count <= maxRememberLength else { return (remaining, nil) }
        return (remaining, fact)
    }

    /// Small local models almost always sneak in a meta preamble ("Sure! Here's the
    /// email you asked for:" / "Of course, here is a draft:") even when the prompt
    /// explicitly forbids it. We strip them defensively — only when they appear as
    /// their own line followed by actual content, so we never accidentally chop a
    /// legitimate single-line answer that happens to start with "Here is...".
    static func stripAssistantPreamble(_ s: String) -> String {
        var lines = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        // If the entire output is one line, it IS the content — never strip.
        guard lines.count > 1 else { return s }

        var keepGoing = true
        while keepGoing, lines.count > 1 {
            keepGoing = false
            let first = lines[0].trimmingCharacters(in: .whitespaces)
            if first.isEmpty {
                lines.removeFirst()
                keepGoing = true
                continue
            }
            if isPreambleLine(first) {
                lines.removeFirst()
                keepGoing = true
            }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static let standaloneAffirmations: Set<String> = [
        "sure", "of course", "certainly", "absolutely",
        "got it", "no problem", "okay", "ok", "yes", "alright"
    ]

    private static let preamblePrefixes: [String] = [
        "here's", "here is", "here are", "here you go",
        "sure, here", "sure! here", "sure here",
        "of course, here", "of course! here",
        "certainly, here", "absolutely, here",
        "below is", "below are",
        "i've drafted", "i have drafted",
        "i'll draft", "i'll write", "i've written", "i have written",
        "i'll give", "i can give"
    ]

    private static func isPreambleLine(_ line: String) -> Bool {
        let lower = line.lowercased()
        let stripped = lower.trimmingCharacters(in: CharacterSet(charactersIn: ".!,;:"))
        if standaloneAffirmations.contains(stripped) { return true }
        // Meta preamble lines end with a colon or period (the content follows on the
        // next line). Without that, the line might be a legitimate sentence that just
        // happens to start with "Here is".
        let endsWithIntroducer = lower.hasSuffix(":") || lower.hasSuffix(".") || lower.hasSuffix("…") || lower.hasSuffix("...")
        guard endsWithIntroducer else { return false }
        return preamblePrefixes.contains(where: lower.hasPrefix)
    }

    /// Wraps a piece of dictation in the standard `<<<` / `>>>` block so the model
    /// treats it as data rather than an instruction directed at it. Used by every
    /// engine in front of the formatter/grammar/structure passes.
    static func wrapAsData(_ text: String) -> String {
        "<<<\n\(text)\n>>>"
    }

    /// System prompt used by every engine's `summariseConversation` call. Engine-
    /// agnostic — the conversation-compaction shape is identical whether we're
    /// driving MLX or Apple Foundation.
    static let summariserSystemPrompt = """
    You are compacting an Assistant Mode conversation so the model can keep \
    following along after older turns have been trimmed. Write a single tight \
    summary (under 200 words). Preserve the user's intent, any names, decisions, \
    drafted text, and outstanding asks. Drop pleasantries and meta. Do NOT add \
    commentary, framing, headers, or preambles — return only the summary text.
    """

    /// Renders one Assistant Mode turn into the SELECTION + INSTRUCTION block shape
    /// the assistant prompt's few-shot examples train on.
    static func renderAssistantUserMessage(selection: String?, instruction: String) -> String {
        let selectionBlock: String
        if let selection, !selection.isEmpty {
            selectionBlock = """
            SELECTION:
            <<<
            \(selection)
            >>>
            """
        } else {
            selectionBlock = "SELECTION: (none — the user has nothing selected)"
        }
        return """
        \(selectionBlock)

        INSTRUCTION:
        <<<
        \(instruction)
        >>>
        """
    }
}

/// Prompt fragments both apps' assistants share.
enum PromptContext {
    /// "The current date and time is Saturday, 6 September 2026 at 23:12 (BST).
    /// …" — computed at call time, so a model that's asked for "tomorrow",
    /// "next Friday" or "this quarter" has an anchor instead of a guess. Local
    /// time and zone, in the user's locale.
    static func currentDateLine(now: Date = Date(), locale: Locale = .current, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = timeZone
        f.dateStyle = .full
        f.timeStyle = .short
        let zone = timeZone.abbreviation(for: now) ?? timeZone.identifier
        return "The current date and time is \(f.string(from: now)) (\(zone)). Resolve relative dates and times — \"tomorrow\", \"next Friday\", \"end of the month\" — from this, and never state a different current date."
    }
}
