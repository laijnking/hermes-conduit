//
//  RBExportView.swift
//  Conduit
//
//  屏 22「导出」：选范围（单条（initialRecordingId 或列表选）/ 今日 / 项目 / 全部 / 多选），
//  选内容（整理稿 md / 转写分段 json / 原声说明），至少勾一项文字包才能生成。
//  POST /export {ids,format:"md"|"json",includeSecret:false} -> {ok,jobId,file,bytes,expiresAt}
//  -> GET /export/{jobId}（application/zip）写 FileManager.temporaryDirectory 并给出 ShareLink。
//  导出包不含音频本体（服务端只支持 md/json 文字包），页面如实告知；不写相册。
//

import SwiftUI
import UIKit

// MARK: - 固定文案

enum RBExportStrings {
    static let title = "导出"
    static let loading = "正在加载录音列表…"
    static let loadFailedTitle = "加载失败"
    static let emptyTitle = "还没有可导出的录音"
    static let emptyMessage = "导出包在 Mac 侧生成：先录一段、上传到 Mac，等它转写整理完成，再回来打包。"
    static let refresh = "刷新"
    static let retry = "重试"
    static let dismiss = "收起"
    static let scopeTitle = "范围"
    static let scopeSingle = "单条"
    static let scopeToday = "今日"
    static let scopeProject = "项目"
    static let scopeAll = "全部"
    static let scopeSelected = "多选"
    static let scopeSingleHint = "选一条录音"
    static let scopeSelectedHint = "勾选要导出的录音"
    static let scopeTodayNone = "今天还没有录音，换个范围再试。"
    static let scopeTodayCountPrefix = "今天共 "
    static let scopeTodayCountSuffix = " 条录音"
    static let scopeAllCountPrefix = "全部共 "
    static let scopeAllCountSuffix = " 条录音"
    static let scopeProjectNone = "这个项目下没有可导出的录音。"
    static let scopeProjectUnavailablePrefix = "项目列表不可用（"
    static let scopeProjectUnavailableSuffix = "），已只保留单条/今日/全部/多选。"
    static let scopeProjectEmpty = "没有可用项目，已只保留单条/今日/全部/多选。"
    static let scopeProjectLoading = "正在读取项目下的录音…"
    static let scopeProjectCountPrefix = "项目共 "
    static let scopeProjectCountSuffix = " 条录音"
    static let scopeInitialPrefix = "已指定录音："
    static let scopeSelectedCountPrefix = "已选 "
    static let scopeSelectedCountSuffix = " 条"
    static let scopeSelectedEmpty = "还没有勾选录音。"
    static let targetsNone = "当前范围没有可导出的录音，换个范围再试。"
    static let optionsTitle = "内容"
    static let optionSummaryTitle = "整理稿（md）"
    static let optionSummaryDetail = "Mac 侧生成的 Markdown 整理稿（out/<id>.md）"
    static let optionTranscriptTitle = "转写分段（json）"
    static let optionTranscriptDetail = "meta.json 与 segments.json 转写分段"
    static let optionAudioTitle = "原声（m4a）"
    static let optionAudioDetail = "导出包暂不含音频本体：服务端只支持 md/json 文字包，勾了也不会打包音频"
    static let formatNote = "服务端一次只打一种包：两个都勾时按 md 出，要 json 转写请只勾「转写分段（json）」。"
    static let missingTargets = "当前范围没有可导出的录音，换个范围再试。"
    static let missingNoContent = "至少勾一项（整理稿（md） / 转写分段（json））。"
    static let missingOnlyAudio = "导出包目前只含文字内容，不支持原声：请再勾选整理稿或转写分段。"
    static let explanation = "导出包是一个 zip：解压后按录音 id 分目录，md 包里是整理稿，json 包里是 meta.json 与 segments.json 转写分段。导出包不含音频本体，音频与原始 meta 仍留在 Mac 的 mac/data/ 下。"
    static let actionSummaryPrefix = "将打包 "
    static let actionSummaryMiddle = " 条录音 · "
    static let actionSummarySuffix = " · 打成 zip 后 24 小时内有效"
    static let formatSummaryMd = "整理稿 md"
    static let formatSummaryJson = "转写分段 json"
    static let packing = "正在打包…"
    static let packingDetailPrefix = "服务端正在把 "
    static let packingDetailSuffix = " 条录音打成 zip，完成后自动下载到这里。"
    static let start = "生成导出包"
    static let regenerate = "重新生成"
    static let doneTitle = "导出包已生成"
    static let shareTitle = "分享 / 保存到文件"
    static let shareHint = "点「分享」把 zip 存进「文件」App；这里缓存的那份在 App 重启后会被系统清掉。"
    static let failedTitle = "导出失败"
    static let byteUnit = " B"
    static let generatedAtPrefix = " · 生成于 "
    static let expiryFallback = "24 小时后自动清理：想留着就现在保存。"
    static let expiryPrefix = "24 小时后自动清理（约 "
    static let expirySuffix = "）：想留着就现在保存。"
    static let savedPathTitle = "保存位置"
    static let copyPath = "复制路径"
    static let copiedPath = "已复制路径"
    static let copyPathFailed = "没有可复制的路径"
    static let missingJobId = "服务端没有返回导出 jobId，请稍后再试。"
    static let writeFailedPrefix = "写入临时文件失败："
    static let create404Unsupported = "服务端还没有导出接口：Mac 服务版本比 App 旧，更新后再试。"
    static let create404Missing = "有录音已不存在，刷新列表后再试。"
    static let download404 = "导出包不存在或已过期（24 小时），重新生成一次即可。"
    static let badIDs = "录音 id 无效，请重新选择范围。"
    static let badFormat = "导出格式不支持，请重新勾选内容。"
    static let formatErrorSuffix = "（"
    static let formatErrorSuffixEnd = "）"
}

// MARK: - 模型

struct RBExportProject: Decodable, Identifiable, Equatable {
    let id: String
    let name: String?
    let category: String?

    var displayName: String {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? id : trimmed
    }

    private enum CodingKeys: String, CodingKey { case id, name, category }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? ""
        name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
        category = (try? c.decodeIfPresent(String.self, forKey: .category)) ?? nil
    }
}

struct RBExportProjectListResponse: Decodable {
    let ok: Bool?
    let projects: [RBExportProject]?

    private enum CodingKeys: String, CodingKey { case ok, projects }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        projects = (try? c.decodeIfPresent([RBExportProject].self, forKey: .projects)) ?? nil
    }
}

struct RBExportProjectRecord: Decodable {
    let recId: String
    let title: String?

    private enum CodingKeys: String, CodingKey { case recId, id, title }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let primary = (try? c.decodeIfPresent(String.self, forKey: .recId)) ?? nil
        let fallback = (try? c.decodeIfPresent(String.self, forKey: .id)) ?? nil
        recId = (primary?.isEmpty == false ? primary : fallback) ?? ""
        title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? nil
    }
}

struct RBExportProjectDetailResponse: Decodable {
    let ok: Bool?
    let records: [RBExportProjectRecord]?

    private enum CodingKeys: String, CodingKey { case ok, records }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        records = (try? c.decodeIfPresent([RBExportProjectRecord].self, forKey: .records)) ?? nil
    }
}

struct RBExportJobResponse: Decodable {
    let ok: Bool?
    let jobId: String?
    let file: String?
    let bytes: Int?
    let expiresAt: String?

    private enum CodingKeys: String, CodingKey { case ok, jobId, file, bytes, expiresAt }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decodeIfPresent(Bool.self, forKey: .ok)) ?? nil
        jobId = (try? c.decodeIfPresent(String.self, forKey: .jobId)) ?? nil
        file = (try? c.decodeIfPresent(String.self, forKey: .file)) ?? nil
        bytes = (try? c.decodeIfPresent(Int.self, forKey: .bytes)) ?? nil
        expiresAt = (try? c.decodeIfPresent(String.self, forKey: .expiresAt)) ?? nil
    }
}

struct RBExportArtifact: Equatable {
    let fileURL: URL
    let fileName: String
    let byteCount: Int
    let finishedAt: Date
    let expiresAt: Date?
}

enum RBExportScope: String, Hashable {
    case single
    case today
    case project
    case all
    case selected

    var title: String {
        switch self {
        case .single: return RBExportStrings.scopeSingle
        case .today: return RBExportStrings.scopeToday
        case .project: return RBExportStrings.scopeProject
        case .all: return RBExportStrings.scopeAll
        case .selected: return RBExportStrings.scopeSelected
        }
    }
}

private enum RBExportPhase: Equatable {
    case idle
    case packing
    case done(RBExportArtifact)
    case failed(String)
}

enum RBExportErrorStage {
    case create
    case download
}

// MARK: - API（全部经 RBAPIClient 代理）

enum RBExportAPI {
    static func recordings() async throws -> [RBLibraryRecording] {
        try await RBRecordingLibraryAPI.list(view: "active")
    }

    static func projects() async throws -> [RBExportProject] {
        let response = try await RBAPIClient.get(
            RBExportProjectListResponse.self,
            path: "brain/projects",
            queryItems: [URLQueryItem(name: "status", value: "active")]
        )
        return (response.projects ?? []).filter { !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func projectRecordingIDs(id: String) async throws -> [String] {
        let response = try await RBAPIClient.get(
            RBExportProjectDetailResponse.self,
            path: "brain/projects/\(id)",
            queryItems: [URLQueryItem(name: "include", value: "all")]
        )
        return (response.records ?? [])
            .map { $0.recId.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// POST /export {ids, format, includeSecret:false}；写令牌由插件注入，不自动重试。
    static func create(ids: [String], format: String) async throws -> RBExportJobResponse {
        try await RBAPIClient.send(
            RBExportJobResponse.self,
            method: "POST",
            path: "export",
            json: [
                "ids": ids,
                "format": format,
                "includeSecret": false
            ]
        )
    }

    /// GET /export/{jobId}：application/zip，不解析 Range。
    static func download(jobId: String) async throws -> (data: Data, filename: String?) {
        let (data, response) = try await RBAPIClient.dataResponse(
            path: "export/\(jobId)",
            accept: "application/zip",
            timeout: 300
        )
        let disposition = response.value(forHTTPHeaderField: "Content-Disposition")
            ?? headerValue(response, "Content-Disposition")
        return (data, filename(from: disposition))
    }

    private static func headerValue(_ response: HTTPURLResponse, _ name: String) -> String? {
        for (key, value) in response.allHeaderFields {
            if let keyString = key as? String, keyString.lowercased() == name.lowercased() {
                return value as? String
            }
        }
        return nil
    }

    private static func filename(from disposition: String?) -> String? {
        guard let disposition, !disposition.isEmpty else { return nil }
        if let range = disposition.range(of: "filename*=", options: .caseInsensitive) {
            let rest = disposition[range.upperBound...]
            let value = rest.split(separator: ";").first.map(String.init) ?? String(rest)
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if let encoded = trimmed.split(separator: "'", maxSplits: 2).last.map(String.init) {
                let unescaped = encoded.removingPercentEncoding ?? encoded
                let cleaned = unescaped.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                if !cleaned.isEmpty { return cleaned }
            }
        }
        if let range = disposition.range(of: "filename=", options: .caseInsensitive) {
            let rest = disposition[range.upperBound...]
            var value = rest.split(separator: ";").first.map(String.init) ?? String(rest)
            value = value.trimmingCharacters(in: .whitespacesAndNewlines)
            value = value.trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            if !value.isEmpty { return value }
        }
        return nil
    }
}

// MARK: - 错误文案（保留 RBAPIError.localizedDescription）

enum RBExportErrorText {
    static func message(for error: Error, stage: RBExportErrorStage) -> String {
        guard let api = error as? RBAPIError else {
            return error.localizedDescription
        }
        let base = api.localizedDescription
        if stage == .create {
            if api.isNotFound {
                var isMissingRecording = api.serverCode == "recording_not_found"
                if case let .http(_, message, _) = api, let message {
                    if message.contains("recording_not_found") { isMissingRecording = true }
                }
                let prefix = isMissingRecording
                    ? RBExportStrings.create404Missing
                    : RBExportStrings.create404Unsupported
                return prefix + RBExportStrings.formatErrorSuffix + base + RBExportStrings.formatErrorSuffixEnd
            }
            if let code = api.serverCode {
                if code == "bad_ids" {
                    return RBExportStrings.badIDs + RBExportStrings.formatErrorSuffix + base
                        + RBExportStrings.formatErrorSuffixEnd
                }
                if code == "bad_format" {
                    return RBExportStrings.badFormat + RBExportStrings.formatErrorSuffix + base
                        + RBExportStrings.formatErrorSuffixEnd
                }
            }
        }
        if stage == .download, api.isNotFound {
            return RBExportStrings.download404 + RBExportStrings.formatErrorSuffix + base
                + RBExportStrings.formatErrorSuffixEnd
        }
        return base
    }
}

// MARK: - 屏 22

struct RBExportView: View {
    var initialRecordingId: String? = nil

    @State private var recordings: [RBLibraryRecording] = []
    @State private var projects: [RBExportProject] = []
    @State private var scope: RBExportScope = .single
    @State private var selectedRecordingId: String?
    @State private var selectedRecordingIds: Set<String> = []
    @State private var selectedProjectId: String?
    @State private var projectRecordIDs: [String] = []
    @State private var projectRecordsLoading = false
    @State private var projectRecordsError: String?
    @State private var includeSummary = true
    @State private var includeTranscript = true
    @State private var includeAudio = false
    @State private var phase: RBExportPhase = .idle
    @State private var isLoading = false
    @State private var hasLoadedOnce = false
    @State private var loadError: String?
    @State private var projectLoadNote: String?
    @State private var notice: String?
    @State private var noticeTask: Task<Void, Never>?
    @State private var working: Task<Void, Never>?
    @State private var didPrime = false

    init(initialRecordingId: String? = nil) {
        self.initialRecordingId = initialRecordingId
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            bodyContent
        }
        .navigationTitle(Text(verbatim: RBExportStrings.title))
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.22")
        .task {
            if !didPrime {
                didPrime = true
                await prime()
            }
        }
        .onDisappear {
            working?.cancel()
            noticeTask?.cancel()
        }
    }

    @ViewBuilder
    private var bodyContent: some View {
        if isLoading && !hasLoadedOnce {
            stateContainer(
                RBStateView(
                    kind: .loading,
                    title: RBExportStrings.loading,
                    identifier: "exportLoading"
                )
            )
        } else if let loadError, !loadError.isEmpty {
            stateContainer(
                RBStateView(
                    kind: .error,
                    title: RBExportStrings.loadFailedTitle,
                    message: loadError,
                    actionTitle: RBExportStrings.retry,
                    action: { retryPrime() },
                    identifier: "exportLoadError"
                )
            )
        } else if recordings.isEmpty && (initialRecordingId ?? "").isEmpty {
            stateContainer(
                RBStateView(
                    kind: .empty,
                    title: RBExportStrings.emptyTitle,
                    message: RBExportStrings.emptyMessage,
                    actionTitle: RBExportStrings.refresh,
                    action: { retryPrime() },
                    identifier: "exportEmpty"
                )
            )
        } else {
            formScroll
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

    private var formScroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let notice, !notice.isEmpty {
                    Text(verbatim: notice)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .conduitGlassControl(cornerRadius: 12, interactive: false)
                        .accessibilityIdentifier("exportNotice")
                }

                resultSection

                RBSectionHeader(title: RBExportStrings.scopeTitle, identifier: "exportScopeTitle")
                RBSegmentedChoice(
                    items: availableScopes.map { (value: $0, title: $0.title) },
                    selection: $scope,
                    identifier: "exportScope"
                )
                .onChange(of: scope) { _, newValue in
                    if newValue == .project, let id = effectiveProjectId, projectRecordIDs.isEmpty {
                        loadProjectRecords(projectId: id)
                    }
                }
                if projects.isEmpty, let note = projectLoadNote, !note.isEmpty {
                    Text(verbatim: note)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("exportProjectNote")
                }
                scopeDetailCard

                optionsCard

                Text(verbatim: RBExportStrings.explanation)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exportExplanation")

                actionCard
            }
            .padding(.horizontal, RBUI.pagePadding)
            .padding(.top, 12)
            .padding(.bottom, 56)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollDismissesKeyboard(.immediately)
    }

    // MARK: - 结果区

    @ViewBuilder
    private var resultSection: some View {
        switch phase {
        case .idle:
            EmptyView()
        case .packing:
            packingCard
        case let .done(artifact):
            doneCard(artifact)
        case let .failed(message):
            failureCard(message)
        }
    }

    private var isPacking: Bool {
        if case .packing = phase { return true }
        return false
    }

    private var packingCard: some View {
        RBCardBox {
            VStack(spacing: 10) {
                ProgressView()
                    .controlSize(.regular)
                Text(verbatim: RBExportStrings.packing)
                    .scaledFont(.subheadline.weight(.semibold))
                Text(verbatim: RBExportStrings.packingDetailPrefix + "\(targetIDs.count)" + RBExportStrings.packingDetailSuffix)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exportProgress")
    }

    private func doneCard(_ artifact: RBExportArtifact) -> some View {
        RBCardBox {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.green)
                Text(verbatim: RBExportStrings.doneTitle)
                    .scaledFont(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: artifact.fileName)
                    .scaledFont(.footnote)
                    .monospaced()
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("exportFileName")
                Text(verbatim: byteText(artifact.byteCount) + RBExportStrings.generatedAtPrefix + timeText(artifact.finishedAt))
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("exportFileSize")
                Text(verbatim: expiryText(artifact.expiresAt))
                    .scaledFont(.caption)
                    .foregroundStyle(.tertiary)
                    .accessibilityIdentifier("exportExpiry")
            }

            HStack(spacing: 8) {
                ShareLink(item: artifact.fileURL) {
                    Text(verbatim: RBExportStrings.shareTitle)
                        .scaledFont(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Capsule().fill(Color.conduitAccent))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("exportShare")

                Button {
                    startGenerate()
                } label: {
                    Text(verbatim: RBExportStrings.regenerate)
                        .scaledFont(.footnote.weight(.semibold))
                        .foregroundStyle(Color.conduitAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Capsule().fill(Color.conduitAccent.opacity(0.12)))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("exportRegenerate")
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(verbatim: RBExportStrings.savedPathTitle)
                        .scaledFont(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button {
                        copyPath(artifact.fileURL.path)
                    } label: {
                        Text(verbatim: RBExportStrings.copyPath)
                            .scaledFont(.caption.weight(.semibold))
                            .foregroundStyle(Color.conduitAccent)
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(Capsule().fill(Color.conduitAccent.opacity(0.12)))
                    }
                    .buttonStyle(PressableButtonStyle())
                    .accessibilityIdentifier("exportCopyPath")
                }
                Text(verbatim: artifact.fileURL.path)
                    .scaledFont(.caption2)
                    .monospaced()
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("exportSavedPath")
            }

            Text(verbatim: RBExportStrings.shareHint)
                .scaledFont(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exportDoneCard")
    }

    private func failureCard(_ message: String) -> some View {
        RBCardBox {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(verbatim: RBExportStrings.failedTitle)
                    .scaledFont(.subheadline.weight(.semibold))
                Spacer(minLength: 0)
            }
            Text(verbatim: message)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("exportError")
            HStack(spacing: 8) {
                Button {
                    startGenerate()
                } label: {
                    Text(verbatim: RBExportStrings.retry)
                        .scaledFont(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 18)
                        .frame(height: 40)
                        .background(Capsule().fill(Color.conduitAccent))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("exportRetry")

                Button {
                    clearResult()
                } label: {
                    Text(verbatim: RBExportStrings.dismiss)
                        .scaledFont(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                        .frame(height: 40)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("exportDismissError")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exportErrorCard")
    }

    // MARK: - 范围详情

    @ViewBuilder
    private var scopeDetailCard: some View {
        RBCardBox {
            switch scope {
            case .single:
                singleScopeContent
            case .today:
                todayScopeContent
            case .project:
                projectScopeContent
            case .all:
                allScopeContent
            case .selected:
                selectedScopeContent
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exportScopeDetail")
    }

    @ViewBuilder
    private var singleScopeContent: some View {
        Text(verbatim: RBExportStrings.scopeSingleHint)
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
        if recordings.isEmpty {
            if let initialRecordingId, !initialRecordingId.isEmpty {
                Text(verbatim: RBExportStrings.scopeInitialPrefix + initialRecordingId)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("exportInitialRecording")
            } else {
                Text(verbatim: RBExportStrings.targetsNone)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            }
        } else {
            ForEach(recordings) { recording in
                let selected = currentSingleID == recording.id
                Button {
                    selectedRecordingId = recording.id
                } label: {
                    choiceRow(
                        title: recording.displayTitle,
                        subtitle: recordingSubtitle(recording),
                        selected: selected,
                        multi: false
                    )
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("exportSingleRow-\(recording.id)")
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
    }

    @ViewBuilder
    private var todayScopeContent: some View {
        let today = todayRecordings
        Text(verbatim: RBExportStrings.scopeTodayCountPrefix + "\(today.count)" + RBExportStrings.scopeTodayCountSuffix)
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("exportTodayCount")
        if today.isEmpty {
            Text(verbatim: RBExportStrings.scopeTodayNone)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
        } else {
            ForEach(today) { recording in
                choiceRow(
                    title: recording.displayTitle,
                    subtitle: recordingSubtitle(recording),
                    selected: true,
                    multi: false
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("exportTodayRow-\(recording.id)")
            }
        }
    }

    @ViewBuilder
    private var projectScopeContent: some View {
        if projects.isEmpty {
            Text(verbatim: projectLoadNote ?? RBExportStrings.scopeProjectEmpty)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("exportProjectNote")
        } else {
            ForEach(projects) { project in
                let selected = effectiveProjectId == project.id
                Button {
                    selectedProjectId = project.id
                    loadProjectRecords(projectId: project.id)
                } label: {
                    choiceRow(
                        title: project.displayName,
                        subtitle: (project.category ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                        selected: selected,
                        multi: false
                    )
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("exportProjectRow-\(project.id)")
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
            if projectRecordsLoading {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(verbatim: RBExportStrings.scopeProjectLoading)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                }
                .accessibilityIdentifier("exportProjectLoading")
            } else if let error = projectRecordsError, !error.isEmpty {
                Text(verbatim: error)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exportProjectRecordsError")
            } else {
                Text(verbatim: RBExportStrings.scopeProjectCountPrefix + "\(projectRecordIDs.count)" + RBExportStrings.scopeProjectCountSuffix)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("exportProjectCount")
                if projectRecordIDs.isEmpty {
                    Text(verbatim: RBExportStrings.scopeProjectNone)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var allScopeContent: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: RBExportStrings.scopeAllCountPrefix + "\(recordings.count)" + RBExportStrings.scopeAllCountSuffix)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("exportAllSummary")
            if recordings.isEmpty {
                Text(verbatim: RBExportStrings.targetsNone)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var selectedScopeContent: some View {
        Text(verbatim: RBExportStrings.scopeSelectedHint)
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
        if recordings.isEmpty {
            Text(verbatim: RBExportStrings.targetsNone)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
        } else {
            ForEach(recordings) { recording in
                let selected = selectedRecordingIds.contains(recording.id)
                Button {
                    toggleSelected(recording.id)
                } label: {
                    choiceRow(
                        title: recording.displayTitle,
                        subtitle: recordingSubtitle(recording),
                        selected: selected,
                        multi: true
                    )
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("exportMultiRow-\(recording.id)")
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
            Text(verbatim: RBExportStrings.scopeSelectedCountPrefix + "\(selectedRecordingIds.count)" + RBExportStrings.scopeSelectedCountSuffix)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("exportSelectedCount")
        }
    }

    private func choiceRow(title: String, subtitle: String, selected: Bool, multi: Bool) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                if !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if multi {
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(selected ? Color.conduitAccent : Color.secondary)
            } else {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(selected ? Color.conduitAccent : Color.secondary)
            }
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    // MARK: - 选项

    private var optionsCard: some View {
        RBCardBox {
            RBSectionHeader(title: RBExportStrings.optionsTitle, identifier: "exportOptionsTitle")
            optionRow(
                title: RBExportStrings.optionSummaryTitle,
                detail: RBExportStrings.optionSummaryDetail,
                isOn: includeSummary,
                identifier: "exportOption-summary"
            ) {
                includeSummary.toggle()
            }
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
            optionRow(
                title: RBExportStrings.optionTranscriptTitle,
                detail: RBExportStrings.optionTranscriptDetail,
                isOn: includeTranscript,
                identifier: "exportOption-transcript"
            ) {
                includeTranscript.toggle()
            }
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
            optionRow(
                title: RBExportStrings.optionAudioTitle,
                detail: RBExportStrings.optionAudioDetail,
                isOn: includeAudio,
                identifier: "exportOption-audio"
            ) {
                includeAudio.toggle()
            }
            if includeSummary && includeTranscript {
                Text(verbatim: RBExportStrings.formatNote)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exportFormatNote")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exportOptions")
    }

    private func optionRow(
        title: String,
        detail: String,
        isOn: Bool,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .scaledFont(.footnote)
                        .foregroundStyle(.primary)
                    Text(verbatim: detail)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(isOn ? Color.conduitAccent : Color.secondary)
                    .padding(.top, 1)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 生成区

    private var actionCard: some View {
        RBCardBox {
            HStack(spacing: 8) {
                Image(systemName: "shippingbox")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(verbatim: actionSummary)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exportActionSummary")
            }
            RBPrimaryButton(
                title: isPacking ? RBExportStrings.packing : RBExportStrings.start,
                systemImage: "square.and.arrow.up",
                isDisabled: !canGenerate,
                identifier: "exportStart"
            ) {
                startGenerate()
            }
            if let reason = missingReason, !reason.isEmpty, !isPacking {
                Text(verbatim: reason)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("exportHint")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("exportActionCard")
    }

    private var actionSummary: String {
        let kind = includeSummary ? RBExportStrings.formatSummaryMd : RBExportStrings.formatSummaryJson
        return RBExportStrings.actionSummaryPrefix + "\(targetIDs.count)"
            + RBExportStrings.actionSummaryMiddle + kind + RBExportStrings.actionSummarySuffix
    }

    private var missingReason: String? {
        if targetIDs.isEmpty { return RBExportStrings.missingTargets }
        if !wantsPackageContent {
            return includeAudio ? RBExportStrings.missingOnlyAudio : RBExportStrings.missingNoContent
        }
        return nil
    }

    // MARK: - 派生数据

    private var availableScopes: [RBExportScope] {
        var scopes: [RBExportScope] = [.single, .today]
        if !projects.isEmpty { scopes.append(.project) }
        scopes.append(.all)
        scopes.append(.selected)
        return scopes
    }

    private var wantsPackageContent: Bool { includeSummary || includeTranscript }
    private var requestFormat: String { includeSummary ? "md" : "json" }
    private var canGenerate: Bool {
        !isPacking && !targetIDs.isEmpty && wantsPackageContent
    }

    private var todayRecordings: [RBLibraryRecording] {
        recordings.filter { recording in
            guard let date = RBDate.parse(recording.recordedAt) else { return false }
            return Calendar.current.isDateInToday(date)
        }
    }

    private var currentSingleID: String? {
        if let selectedRecordingId, !selectedRecordingId.isEmpty { return selectedRecordingId }
        if let initialRecordingId, !initialRecordingId.isEmpty { return initialRecordingId }
        return recordings.first?.id
    }

    private var effectiveProjectId: String? {
        if let selectedProjectId, !selectedProjectId.isEmpty { return selectedProjectId }
        return projects.first?.id
    }

    private var targetIDs: [String] {
        switch scope {
        case .single:
            guard let id = currentSingleID, !id.isEmpty else { return [] }
            return [id]
        case .today:
            return todayRecordings.map { $0.id }
        case .project:
            return projectRecordIDs
        case .all:
            return recordings.map { $0.id }
        case .selected:
            return recordings.map { $0.id }.filter { selectedRecordingIds.contains($0) }
        }
    }

    private func recordingSubtitle(_ recording: RBLibraryRecording) -> String {
        RBUI.dateText(recording.recordedAt) + " · " + recording.durationText
    }

    private func toggleSelected(_ id: String) {
        if selectedRecordingIds.contains(id) {
            selectedRecordingIds.remove(id)
        } else {
            selectedRecordingIds.insert(id)
        }
    }

    // MARK: - 加载

    private func retryPrime() {
        Task { @MainActor in
            await prime()
        }
    }

    @MainActor
    private func prime() async {
        isLoading = true
        loadError = nil
        do {
            let loaded = try await RBExportAPI.recordings()
            recordings = loaded
        } catch is CancellationError {
            isLoading = false
            return
        } catch {
            recordings = []
            loadError = error.localizedDescription
            isLoading = false
            return
        }

        do {
            let loadedProjects = try await RBExportAPI.projects()
            projects = loadedProjects
            projectLoadNote = loadedProjects.isEmpty ? RBExportStrings.scopeProjectEmpty : nil
        } catch is CancellationError {
            isLoading = false
            return
        } catch {
            projects = []
            projectLoadNote = RBExportStrings.scopeProjectUnavailablePrefix
                + error.localizedDescription
                + RBExportStrings.scopeProjectUnavailableSuffix
        }

        if let initialRecordingId, !initialRecordingId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            selectedRecordingId = initialRecordingId
            selectedRecordingIds.insert(initialRecordingId)
            scope = .single
        } else if selectedRecordingId == nil {
            selectedRecordingId = recordings.first?.id
        }
        if selectedRecordingId == nil {
            selectedRecordingId = recordings.first?.id
        }
        if scope == .project, projects.isEmpty {
            scope = .single
        }
        if selectedProjectId == nil {
            selectedProjectId = projects.first?.id
        }
        hasLoadedOnce = true
        isLoading = false
        if let projectId = effectiveProjectId {
            loadProjectRecords(projectId: projectId)
        }
    }

    private func loadProjectRecords(projectId: String) {
        Task { @MainActor in
            await performLoadProjectRecords(projectId: projectId)
        }
    }

    @MainActor
    private func performLoadProjectRecords(projectId: String) async {
        projectRecordsLoading = true
        projectRecordsError = nil
        do {
            let ids = try await RBExportAPI.projectRecordingIDs(id: projectId)
            if effectiveProjectId == projectId {
                projectRecordIDs = ids
            }
        } catch is CancellationError {
            projectRecordsLoading = false
            return
        } catch {
            if effectiveProjectId == projectId {
                projectRecordIDs = []
                projectRecordsError = error.localizedDescription
            }
        }
        projectRecordsLoading = false
    }

    // MARK: - 生成 / 下载

    private func startGenerate() {
        guard canGenerate else { return }
        working?.cancel()
        let ids = targetIDs
        let format = requestFormat
        phase = .packing
        working = Task { @MainActor in
            await performGenerate(ids: ids, format: format)
        }
    }

    @MainActor
    private func performGenerate(ids: [String], format: String) async {
        let job: RBExportJobResponse
        do {
            job = try await RBExportAPI.create(ids: ids, format: format)
        } catch is CancellationError {
            phase = .idle
            return
        } catch {
            phase = .failed(RBExportErrorText.message(for: error, stage: .create))
            return
        }
        let jobId = (job.jobId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !jobId.isEmpty else {
            phase = .failed(RBExportStrings.missingJobId)
            return
        }
        do {
            try Task.checkCancellation()
            let download = try await RBExportAPI.download(jobId: jobId)
            try Task.checkCancellation()
            let rawName = download.filename ?? (job.file ?? "")
            let name = sanitizedFilename(rawName.isEmpty ? "\(jobId).zip" : rawName)
            let url: URL
            do {
                url = try writeTemporaryFile(download.data, filename: name)
            } catch {
                phase = .failed(RBExportStrings.writeFailedPrefix + error.localizedDescription)
                return
            }
            phase = .done(
                RBExportArtifact(
                    fileURL: url,
                    fileName: url.lastPathComponent,
                    byteCount: download.data.count,
                    finishedAt: Date(),
                    expiresAt: RBDate.parse(job.expiresAt)
                )
            )
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(RBExportErrorText.message(for: error, stage: .download))
        }
    }

    private func writeTemporaryFile(_ data: Data, filename: String) throws -> URL {
        let manager = FileManager.default
        let directory = manager.temporaryDirectory
            .appendingPathComponent("recordbean-export", isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        if let old = try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) {
            for item in old { try? manager.removeItem(at: item) }
        }
        let url = directory.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func sanitizedFilename(_ raw: String) -> String {
        var name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { name = "recordbean-export.zip" }
        for bad in ["/", ":", "\\"] {
            name = name.replacingOccurrences(of: bad, with: "-")
        }
        if !name.lowercased().hasSuffix(".zip") { name += ".zip" }
        return String(name.prefix(120))
    }

    @MainActor
    private func clearResult() {
        working?.cancel()
        working = nil
        if case .idle = phase { return }
        phase = .idle
    }

    // MARK: - 文案格式

    private func byteText(_ bytes: Int) -> String {
        if bytes < 1024 {
            return "\(max(bytes, 0))" + RBExportStrings.byteUnit
        }
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: Int64(bytes))
    }

    private func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy年M月d日 HH:mm"
        return formatter.string(from: date)
    }

    private func expiryText(_ expiresAt: Date?) -> String {
        guard let expiresAt else { return RBExportStrings.expiryFallback }
        return RBExportStrings.expiryPrefix + timeText(expiresAt) + RBExportStrings.expirySuffix
    }

    @MainActor
    private func copyPath(_ path: String) {
        guard !path.isEmpty else {
            showNotice(RBExportStrings.copyPathFailed)
            return
        }
        UIPasteboard.general.string = path
        showNotice(RBExportStrings.copiedPath)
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
