//
//  RBShareView.swift
//  Conduit
//
//  屏 14「分享」：拉取 GET recordings/{id}/summary 与 /note（可选），把整理稿
//  解析成分享卡内容（标题/日期/时长/导语/要点/原话），三种样式（极简/要点/原话）；
//  ImageRenderer 以 360×450 逻辑尺寸、scale 3 渲染 1080×1350 PNG 到临时目录，
//  给出临时文件路径 + 复制路径，系统分享用 ShareLink。
//  不写相册、不申请相册权限；分享图只带文字，不含原声。缺内容时落空态，不编造。
//

import SwiftUI
import UIKit

// MARK: - 固定文案

enum RBShareStrings {
    static let title = "分享"
    static let loadingTitle = "正在准备分享卡…"
    static let emptyTitle = "这条录音还没有整理结果"
    static let emptyMessage = "转写整理完成后回来，就能把要点做成一张图。"
    static let errorTitle = "分享卡没能生成"
    static let retry = "重试"
    static let styleTitle = "样式"
    static let styleMinimal = "极简"
    static let styleBullets = "要点"
    static let styleQuote = "原话"
    static let saveTitle = "保存图片"
    static let saveSubtitle = "PNG 1080 × 1350 · 只带文字，不含原声"
    static let saveSubtitleDone = "已生成到临时目录，可以再存一次"
    static let shareTitle = "分享"
    static let shareSubtitle = "打开系统分享面板，发到任意 App"
    static let shareSubtitleNotReady = "先生成图片，再打开系统分享面板"
    static let savedPathTitle = "已保存到临时文件"
    static let copyPath = "复制路径"
    static let copiedPath = "已复制路径"
    static let copyPathFailed = "没有可复制的路径"
    static let copyFailedTitle = "复制路径"
    static let savedFooter = "图片只写到临时目录，系统会自动清理；要长期保留请用系统分享面板保存到「文件」或相册。"
    static let imageFooter = "分享图只带文字，不含原声与人声。"
    static let brand = "录音豆"
    static let textOnly = "仅文字"
    static let imageFailed = "没能生成图片，请稍后重试。"
    static let writeFailedPrefix = "写入临时图片失败："
    static let loadFailedPrefix = "读取整理结果失败："
    static let refresh = "刷新"
}

// MARK: - 样式

enum RBShareCardStyle: String, CaseIterable, Identifiable {
    case minimal
    case bullets
    case quote

    var id: String { rawValue }

    var title: String {
        switch self {
        case .minimal: return RBShareStrings.styleMinimal
        case .bullets: return RBShareStrings.styleBullets
        case .quote: return RBShareStrings.styleQuote
        }
    }

    /// XCUITest 标识：shareStyle-minimal / shareStyle-bullets / shareStyle-quote
    var accessibilityID: String { "shareStyle-\(rawValue)" }
}

// MARK: - summary / note 模型

struct RBShareSummarySection: Decodable, Equatable {
    let key: String?
    let heading: String?
    let kind: String?
    let body: String?
    let items: [String]

    private enum CodingKeys: String, CodingKey { case key, heading, kind, body, items }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? c.decodeIfPresent(String.self, forKey: .key)) ?? nil
        heading = (try? c.decodeIfPresent(String.self, forKey: .heading)) ?? nil
        kind = (try? c.decodeIfPresent(String.self, forKey: .kind)) ?? nil
        body = (try? c.decodeIfPresent(String.self, forKey: .body)) ?? nil
        items = (try? c.decodeIfPresent([String].self, forKey: .items)) ?? []
    }
}

struct RBShareSummaryQuote: Decodable, Equatable {
    let text: String
    let segmentId: String?
    let start: Double?

    private enum CodingKeys: String, CodingKey { case text, segmentId, start }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = (try? c.decodeIfPresent(String.self, forKey: .text)) ?? ""
        segmentId = (try? c.decodeIfPresent(String.self, forKey: .segmentId)) ?? nil
        start = (try? c.decodeIfPresent(Double.self, forKey: .start)) ?? nil
    }
}

struct RBShareSummaryResponse: Decodable, Equatable {
    let ok: Bool?
    let id: String?
    let title: String?
    let sections: [RBShareSummarySection]
    let quotes: [RBShareSummaryQuote]
    let parseError: String?

    private enum CodingKeys: String, CodingKey {
        case ok, id, title, sections, quotes, parseError
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil
        sections = (try? c.decodeIfPresent([RBShareSummarySection].self, forKey: .sections)) ?? []
        quotes = (try? c.decodeIfPresent([RBShareSummaryQuote].self, forKey: .quotes)) ?? []
        parseError = (try? c.decodeIfPresent(String.self, forKey: .parseError)) ?? nil
    }
}

// MARK: - Markdown 解析（只取纯文本块）

private enum RBShareMarkdownBlock: Equatable {
    case heading(String)
    case paragraph(String)
    case bullet(String)
    case quote([String])
}

private enum RBShareMarkdownParser {
    static func blocks(from markdown: String) -> [RBShareMarkdownBlock] {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        var blocks: [RBShareMarkdownBlock] = []
        var paragraphLines: [String] = []
        var quoteLines: [String] = []
        var inCode = false
        var inComment = false

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            blocks.append(.paragraph(paragraphLines.joined(separator: " ")))
            paragraphLines = []
        }

        func flushQuote() {
            guard !quoteLines.isEmpty else { return }
            blocks.append(.quote(quoteLines))
            quoteLines = []
        }

        for rawLine in normalized.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                flushParagraph()
                flushQuote()
                inCode.toggle()
                continue
            }
            if inCode { continue }
            if line.contains("<!--") { inComment = true }
            if inComment {
                if line.contains("-->") { inComment = false }
                continue
            }
            if line.isEmpty || isRule(line) {
                flushParagraph()
                flushQuote()
                continue
            }
            if line.hasPrefix(">") {
                flushParagraph()
                var content = line
                while content.hasPrefix(">") {
                    content.removeFirst()
                    content = content.trimmingCharacters(in: .whitespaces)
                }
                let cleaned = cleanInline(content)
                if !cleaned.isEmpty { quoteLines.append(cleaned) }
                continue
            }
            flushQuote()
            if line.hasPrefix("#") {
                flushParagraph()
                let text = String(line.drop(while: { $0 == "#" }))
                    .trimmingCharacters(in: .whitespaces)
                let cleaned = cleanInline(text)
                if !cleaned.isEmpty { blocks.append(.heading(cleaned)) }
                continue
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flushParagraph()
                let text = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces)
                let cleaned = cleanInline(text)
                if !cleaned.isEmpty { blocks.append(.bullet(cleaned)) }
                continue
            }
            if let ordered = orderedItemText(line) {
                flushParagraph()
                let cleaned = cleanInline(ordered)
                if !cleaned.isEmpty { blocks.append(.bullet(cleaned)) }
                continue
            }
            if line.hasPrefix("|") { 
                flushParagraph()
                continue
            }
            paragraphLines.append(line)
        }
        flushParagraph()
        flushQuote()
        return blocks
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3 else { return false }
        let allowed = Set("-_*")
        guard compact.allSatisfy({ allowed.contains($0) }) else { return false }
        return compact.hasPrefix("---") || compact.hasPrefix("___") || compact.hasPrefix("***")
    }

    private static func orderedItemText(_ line: String) -> String? {
        var digits = ""
        var rest = Substring(line)
        while let first = rest.first, first.isNumber {
            digits.append(first)
            rest = rest.dropFirst()
        }
        guard !digits.isEmpty, rest.hasPrefix(".") || rest.hasPrefix("、") || rest.hasPrefix(")") else {
            return nil
        }
        rest = rest.dropFirst()
        let text = rest.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : text
    }

    static func cleanInline(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        // 链接 [文本](地址) → 文本
        if let regex = try? NSRegularExpression(pattern: "\\[([^\\]]+)\\]\\([^)]+\\)") {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            text = regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: "$1")
        }
        for token in ["**", "__", "~~", "`", "*"] {
            text = text.replacingOccurrences(of: token, with: "")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 分享卡内容（纯数据）

struct RBShareCardContent: Equatable {
    var title: String
    var dateText: String
    var durationText: String
    var lede: String
    var bullets: [String]
    var quotes: [String]

    /// 有没有可上卡的内容（没有就落空态，而不是出一张只有标题的空卡）。
    var hasSource: Bool { !lede.isEmpty || !bullets.isEmpty || !quotes.isEmpty }

    static func make(
        recording: RBLibraryRecording,
        summary: RBShareSummaryResponse?,
        noteText: String?
    ) -> RBShareCardContent {
        let rawMarkdown = (noteText ?? recording.summary ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var paragraphs: [String] = []
        var bulletLines: [String] = []
        var quoteLines: [String] = []
        var headingTitle: String?

        if !rawMarkdown.isEmpty {
            for block in RBShareMarkdownParser.blocks(from: rawMarkdown) {
                switch block {
                case let .heading(text):
                    if headingTitle == nil {
                        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !trimmed.isEmpty { headingTitle = trimmed }
                    }
                case let .paragraph(text):
                    let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !line.isEmpty { paragraphs.append(line) }
                case let .bullet(text):
                    let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !line.isEmpty { bulletLines.append(line) }
                case let .quote(lines):
                    quoteLines.append(contentsOf: lines)
                }
            }
        }

        let serverTitle = (summary?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let serverBullets = (summary?.sections ?? [])
            .flatMap { $0.items }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let serverQuotes = (summary?.quotes ?? [])
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let serverLede = ((summary?.sections ?? []).first?.body ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let localTitle = (recording.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let title: String
        if !serverTitle.isEmpty {
            title = serverTitle
        } else if !localTitle.isEmpty {
            title = localTitle
        } else if let headingTitle, !headingTitle.isEmpty {
            title = headingTitle
        } else {
            title = recording.displayTitle
        }

        let bulletSource: [String]
        if !bulletLines.isEmpty {
            bulletSource = bulletLines
        } else if !serverBullets.isEmpty {
            bulletSource = serverBullets
        } else {
            bulletSource = sentences(from: paragraphs)
        }

        let quoteSource: [String]
        if !quoteLines.isEmpty {
            quoteSource = quoteLines
        } else if !serverQuotes.isEmpty {
            quoteSource = serverQuotes
        } else {
            quoteSource = Array(paragraphs.prefix(2))
        }

        let lede: String
        if let first = paragraphs.first, !first.isEmpty {
            lede = first
        } else if !serverLede.isEmpty {
            lede = serverLede
        } else {
            lede = bulletSource.first ?? ""
        }

        var dateText = "—"
        if let date = RBDate.parse(recording.recordedAt) {
            dateText = RBShareDateFormatter.date.string(from: date)
        }

        return RBShareCardContent(
            title: title,
            dateText: dateText,
            durationText: recording.durationText,
            lede: lede,
            bullets: Array(bulletSource.prefix(5)),
            quotes: Array(quoteSource.prefix(3))
        )
    }

    private static func sentences(from paragraphs: [String]) -> [String] {
        var result: [String] = []
        for paragraph in paragraphs {
            let pieces = paragraph.split(separator: "。", omittingEmptySubsequences: true)
            for piece in pieces {
                let line = String(piece).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !line.isEmpty else { continue }
                result.append(line.count > 42 ? String(line.prefix(40)) + "…" : line + "。")
                if result.count >= 3 { return result }
            }
        }
        return result
    }
}

private enum RBShareDateFormatter {
    static let date: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy · MM · dd"
        return formatter
    }()
}

// MARK: - 配色（固定色，保证 ImageRenderer 导出的图与预览一致）

private struct RBSharePalette {
    let card: Color
    let text: Color
    let muted: Color
    let faint: Color
    let accent: Color
    let line: Color

    init(colorScheme: ColorScheme) {
        if colorScheme == .dark {
            card = Color(red: 0.12, green: 0.12, blue: 0.13)
            text = Color(red: 0.96, green: 0.95, blue: 0.93)
            muted = Color(red: 0.76, green: 0.75, blue: 0.73)
            faint = Color(red: 0.56, green: 0.55, blue: 0.53)
            accent = Color(red: 0.88, green: 0.64, blue: 0.30)
            line = Color.white.opacity(0.14)
        } else {
            card = Color(red: 0.99, green: 0.98, blue: 0.96)
            text = Color(red: 0.13, green: 0.12, blue: 0.11)
            muted = Color(red: 0.37, green: 0.35, blue: 0.32)
            faint = Color(red: 0.55, green: 0.53, blue: 0.50)
            accent = Color(red: 0.74, green: 0.48, blue: 0.16)
            line = Color.black.opacity(0.12)
        }
    }
}

// MARK: - 卡片画布（预览与导出共用）

private struct RBShareCardCanvas: View {
    static let baseWidth: CGFloat = 360
    static let baseHeight: CGFloat = 450

    let style: RBShareCardStyle
    let content: RBShareCardContent

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = RBSharePalette(colorScheme: colorScheme)
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Fixed size: 分享卡按 360×450 固定画布渲染导出 1080×1350 PNG，不随系统字号缩放
                Text(verbatim: content.dateText)
                    .font(.system(size: 11, weight: .medium))
                    .tracking(1)
                    .foregroundStyle(palette.accent)
                Spacer(minLength: 0)
                // Fixed size: 分享卡按 360×450 固定画布渲染导出 1080×1350 PNG，不随系统字号缩放
                Text(verbatim: content.durationText)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(palette.muted)
            }

                // Fixed size: 分享卡按 360×450 固定画布渲染导出 1080×1350 PNG，不随系统字号缩放
            Text(verbatim: content.title)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(palette.text)
                .lineLimit(3)
                .lineSpacing(3)
                .padding(.top, 12)

            styleBody(palette: palette)

            Spacer(minLength: 12)

            Rectangle()
                .fill(palette.line)
                .frame(height: 1)

            HStack(spacing: 4) {
                // Fixed size: 分享卡按 360×450 固定画布渲染导出 1080×1350 PNG，不随系统字号缩放
                Text(verbatim: RBShareStrings.brand)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.muted)
                Spacer(minLength: 0)
                // Fixed size: 分享卡按 360×450 固定画布渲染导出 1080×1350 PNG，不随系统字号缩放
                Text(verbatim: RBShareStrings.textOnly)
                    .font(.system(size: 11))
                    .foregroundStyle(palette.faint)
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: Self.baseWidth, height: Self.baseHeight, alignment: .topLeading)
        .background(palette.card)
        .dynamicTypeSize(.large)
    }

    @ViewBuilder
    private func styleBody(palette: RBSharePalette) -> some View {
        switch style {
        case .minimal:
                // Fixed size: 分享卡按 360×450 固定画布渲染导出 1080×1350 PNG，不随系统字号缩放
            Text(verbatim: content.lede.isEmpty ? content.bullets.joined(separator: " ") : content.lede)
                .font(.system(size: 15))
                .foregroundStyle(palette.muted)
                .lineSpacing(4)
                .lineLimit(7)
                .padding(.top, 12)
                .frame(maxWidth: .infinity, alignment: .leading)

        case .bullets:
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(content.bullets.prefix(5).enumerated()), id: \.offset) { _, bullet in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Circle()
                            .fill(palette.accent)
                            .frame(width: 5, height: 5)
                            .offset(y: -2)
                // Fixed size: 分享卡按 360×450 固定画布渲染导出 1080×1350 PNG，不随系统字号缩放
                        Text(verbatim: bullet)
                            .font(.system(size: content.bullets.count > 3 ? 12 : 14))
                            .foregroundStyle(palette.text)
                            .lineSpacing(3)
                            .lineLimit(2)
                    }
                }
            }
            .padding(.top, 12)
            .frame(maxWidth: .infinity, alignment: .leading)

        case .quote:
            VStack(alignment: .leading, spacing: 12) {
                ForEach(Array(content.quotes.prefix(3).enumerated()), id: \.offset) { _, quote in
                    HStack(alignment: .top, spacing: 8) {
                        Rectangle()
                            .fill(palette.accent)
                            .frame(width: 2)
                            .frame(maxHeight: .infinity)
                // Fixed size: 分享卡按 360×450 固定画布渲染导出 1080×1350 PNG，不随系统字号缩放
                        Text(verbatim: "「\(quote)」")
                            .font(.system(size: 16, design: .serif))
                            .foregroundStyle(palette.text)
                            .lineSpacing(4)
                            .lineLimit(3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.top, 12)
        }
    }
}

// MARK: - 屏 14

struct RBShareView: View {
    let recording: RBLibraryRecording

    @Environment(\.colorScheme) private var colorScheme

    @State private var style: RBShareCardStyle = .minimal
    @State private var summary: RBShareSummaryResponse?
    @State private var noteText: String?
    @State private var isLoading = true
    @State private var didLoad = false
    @State private var loadError: String?
    @State private var exportedURL: URL?
    @State private var exportError: String?
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?

    init(recording: RBLibraryRecording) {
        self.recording = recording
    }

    private var content: RBShareCardContent {
        RBShareCardContent.make(recording: recording, summary: summary, noteText: noteText)
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            bodyContent
        }
        .navigationTitle(Text(verbatim: RBShareStrings.title))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.14")
        .task {
            if !didLoad { await load() }
        }
        .onDisappear {
            noticeTask?.cancel()
        }
    }

    @ViewBuilder
    private var bodyContent: some View {
        if isLoading && !content.hasSource {
            stateContainer(
                RBStateView(
                    kind: .loading,
                    title: RBShareStrings.loadingTitle,
                    identifier: "shareLoading"
                )
            )
        } else if let loadError, !content.hasSource {
            stateContainer(
                RBStateView(
                    kind: .error,
                    title: RBShareStrings.errorTitle,
                    message: loadError,
                    actionTitle: RBShareStrings.retry,
                    action: { retryLoad() },
                    identifier: "shareError"
                )
            )
        } else if !content.hasSource {
            stateContainer(
                RBStateView(
                    kind: .empty,
                    title: RBShareStrings.emptyTitle,
                    message: RBShareStrings.emptyMessage,
                    identifier: "shareEmpty"
                )
            )
        } else {
            mainScroll
        }
    }

    private func stateContainer<Content: View>(_ content: Content) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                content
                Spacer(minLength: 0)
            }
            .padding(.horizontal, RBUI.pagePadding)
            .padding(.top, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    private var mainScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let loadError, !loadError.isEmpty {
                    RBErrorBanner(
                        message: loadError,
                        onRetry: { retryLoad() },
                        identifier: "shareLoadError"
                    )
                }
                if let notice, !notice.isEmpty {
                    Text(verbatim: notice)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .conduitGlassControl(cornerRadius: 12, interactive: false)
                        .accessibilityIdentifier("shareNotice")
                }

                previewCard
                    .padding(.top, 2)

                RBSectionHeader(title: RBShareStrings.styleTitle, identifier: "shareStyleTitle")
                styleSwitcher

                actionCard
                    .padding(.top, 2)

                if let exportError, !exportError.isEmpty {
                    Text(verbatim: exportError)
                        .scaledFont(.footnote)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("shareExportError")
                }

                if let exportedURL {
                    savedPathCard(exportedURL)
                }

                Text(verbatim: RBShareStrings.imageFooter)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
                    .accessibilityIdentifier("shareFooter")
            }
            .padding(.horizontal, RBUI.pagePadding)
            .padding(.top, 12)
            .padding(.bottom, 56)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    /// 预览：1080×1350 的卡片等比缩到可用宽度。
    private var previewCard: some View {
        GeometryReader { proxy in
            let scale = proxy.size.width / RBShareCardCanvas.baseWidth
            RBShareCardCanvas(style: style, content: content)
                .environment(\.colorScheme, colorScheme)
                .frame(width: RBShareCardCanvas.baseWidth, height: RBShareCardCanvas.baseHeight)
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .aspectRatio(
            RBShareCardCanvas.baseWidth / RBShareCardCanvas.baseHeight,
            contentMode: .fit
        )
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shareCardPreview")
    }

    private var styleSwitcher: some View {
        HStack(spacing: 4) {
            ForEach(RBShareCardStyle.allCases) { item in
                let selected = style == item
                Button {
                    guard style != item else { return }
                    style = item
                    exportedURL = nil
                    exportError = nil
                } label: {
                    Text(verbatim: item.title)
                        .scaledFont(.footnote.weight(selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(selected ? Color.primary.opacity(0.10) : Color.clear)
                        )
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier(item.accessibilityID)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(4)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shareStyleSegment")
    }

    private var actionCard: some View {
        VStack(spacing: 0) {
            Button {
                exportImage()
            } label: {
                actionRow(
                    symbol: exportedURL == nil ? "square.and.arrow.down" : "checkmark.circle",
                    tint: exportedURL == nil ? Color.conduitAccent : Color.green,
                    title: RBShareStrings.saveTitle,
                    subtitle: exportedURL == nil ? RBShareStrings.saveSubtitle : RBShareStrings.saveSubtitleDone
                )
            }
            .buttonStyle(PressableButtonStyle())
            .accessibilityIdentifier("shareSave")

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
                .padding(.horizontal, 16)

            if let exportedURL {
                ShareLink(item: exportedURL) {
                    actionRow(
                        symbol: "square.and.arrow.up",
                        tint: Color.conduitAccent,
                        title: RBShareStrings.shareTitle,
                        subtitle: RBShareStrings.shareSubtitle
                    )
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("shareSystem")
            } else {
                Button {
                    exportImage()
                } label: {
                    actionRow(
                        symbol: "square.and.arrow.up",
                        tint: Color.secondary,
                        title: RBShareStrings.shareTitle,
                        subtitle: RBShareStrings.shareSubtitleNotReady
                    )
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityHint(Text(verbatim: RBShareStrings.shareSubtitleNotReady))
                .accessibilityIdentifier("shareSystem")
            }
        }
        .conduitGlassControl(cornerRadius: 20, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shareActionCard")
    }

    private func actionRow(symbol: String, tint: Color, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .scaledFont(.body)
                    .foregroundStyle(.primary)
                Text(verbatim: subtitle)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .frame(height: 64)
        .contentShape(Rectangle())
    }

    private func savedPathCard(_ url: URL) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.conduitAccent)
                Text(verbatim: RBShareStrings.savedPathTitle)
                    .scaledFont(.footnote.weight(.semibold))
                Spacer(minLength: 8)
                Button {
                    copyPath(url.path)
                } label: {
                    Text(verbatim: RBShareStrings.copyPath)
                        .scaledFont(.caption.weight(.semibold))
                        .foregroundStyle(Color.conduitAccent)
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(Capsule().fill(Color.conduitAccent.opacity(0.12)))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("shareCopyPath")
            }
            Text(verbatim: url.path)
                .scaledFont(.caption2)
                .monospaced()
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("shareSavedPath")
            Text(verbatim: RBShareStrings.savedFooter)
                .scaledFont(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("shareSavedCard")
    }

    // MARK: - 加载

    private func retryLoad() {
        Task { @MainActor in
            await load()
        }
    }

    @MainActor
    private func load() async {
        didLoad = true
        isLoading = true
        loadError = nil
        async let summaryResult = loadSummary()
        async let noteResult = loadNote()
        let (loadedSummary, loadedNote) = await (summaryResult, noteResult)
        summary = loadedSummary.value
        noteText = loadedNote.value
        var errors: [String] = []
        if let error = loadedSummary.error { errors.append(error) }
        if let error = loadedNote.error { errors.append(error) }
        loadError = errors.isEmpty ? nil : errors.joined(separator: "；")
        isLoading = false
    }

    private func loadSummary() async -> (value: RBShareSummaryResponse?, error: String?) {
        do {
            guard let data = try await RBRecordingLibraryAPI.summaryData(id: recording.id) else {
                return (nil, nil)
            }
            let decoded = try? RBAPIClient.decoder.decode(RBShareSummaryResponse.self, from: data)
            return (decoded, nil)
        } catch is CancellationError {
            return (nil, nil)
        } catch {
            return (nil, RBShareStrings.loadFailedPrefix + error.localizedDescription)
        }
    }

    private func loadNote() async -> (value: String?, error: String?) {
        do {
            let text = try await RBRecordingLibraryAPI.text(id: recording.id, kind: "note")
            let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return (trimmed.isEmpty ? nil : trimmed, nil)
        } catch is CancellationError {
            return (nil, nil)
        } catch {
            return (nil, RBShareStrings.loadFailedPrefix + error.localizedDescription)
        }
    }

    // MARK: - 渲染与动作

    @MainActor
    private func exportImage() {
        let canvas = RBShareCardCanvas(style: style, content: content)
            .environment(\.colorScheme, colorScheme)
        let renderer = ImageRenderer(content: canvas)
        renderer.scale = 3
        renderer.proposedSize = ProposedViewSize(
            width: RBShareCardCanvas.baseWidth,
            height: RBShareCardCanvas.baseHeight
        )
        renderer.isOpaque = true

        guard let image = renderer.uiImage, let data = image.pngData() else {
            exportError = RBShareStrings.imageFailed
            exportedURL = nil
            return
        }

        let safeId = safeFileComponent(recording.id)
        let name = "recordbean-share-\(safeId)-\(style.rawValue).png"
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("recordbean-share", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let url = directory.appendingPathComponent(name)
            try data.write(to: url, options: .atomic)
            exportedURL = url
            exportError = nil
        } catch {
            exportedURL = nil
            exportError = RBShareStrings.writeFailedPrefix + error.localizedDescription
        }
    }

    private func safeFileComponent(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { value = "recording" }
        for bad in ["/", ":", "\\", " ", "?"] {
            value = value.replacingOccurrences(of: bad, with: "-")
        }
        return String(value.prefix(64))
    }

    @MainActor
    private func copyPath(_ path: String) {
        guard !path.isEmpty else {
            showNotice(RBShareStrings.copyPathFailed)
            return
        }
        UIPasteboard.general.string = path
        showNotice(RBShareStrings.copiedPath)
    }

    @MainActor
    private func showNotice(_ text: String) {
        noticeTask?.cancel()
        notice = text
        noticeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            if notice == text { notice = nil }
        }
    }
}
