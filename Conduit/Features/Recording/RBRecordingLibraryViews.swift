//
//  RBRecordingLibraryViews.swift
//  Conduit
//
//  Phase 1 第一片：录音 tab 的「最近录音」入口、全部录音列表与详情
//  （详情含经代理回放、转写原文、整理稿、改名、永久删除）。
//

import AVFoundation
import SwiftUI

/// 录音 tab 根页的「最近录音」卡片入口：录完并上传后从这里进入列表/详情。
struct RBRecordingRecentCard: View {
    @ObservedObject private var store = RBRecordingLibraryStore.shared

    private var subtitle: String {
        if store.isLoading && store.recordings.isEmpty { return "正在加载…" }
        if let error = store.errorMessage, store.recordings.isEmpty { return error }
        if store.recordings.isEmpty { return "还没有已上传的录音" }
        let latest = store.recordings[0]
        return "\(store.recordings.count) 条 · 最新：\(latest.displayTitle)"
    }

    var body: some View {
        NavigationLink {
            RBRecordingLibraryListView()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "waveform")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "最近录音")
                        .scaledFont(.subheadline.weight(.semibold))
                    Text(verbatim: subtitle)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .conduitGlassControl(cornerRadius: 20)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("recording.library.entry")
        .task { await store.refresh() }
    }
}

/// 全部录音列表（第一期先展示 active 视图，详情/回放/改名/删除可操作）。
struct RBRecordingLibraryListView: View {
    @ObservedObject private var store = RBRecordingLibraryStore.shared
    @State private var query = ""

    private var filtered: [RBLibraryRecording] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return store.recordings }
        return store.recordings.filter {
            $0.displayTitle.lowercased().contains(q)
                || ($0.category ?? "").lowercased().contains(q)
                || ($0.summary ?? "").lowercased().contains(q)
        }
    }

    var body: some View {
        ZStack {
            ConduitBackdrop(drifts: false)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    TextField("搜索标题、分类、摘要", text: $query)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .scaledFont(.subheadline)
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .accessibilityIdentifier("recording.library.search")
                    if let error = store.errorMessage, store.recordings.isEmpty {
                        Text(verbatim: error)
                            .scaledFont(.footnote)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .conduitGlassControl(cornerRadius: 16, interactive: false)
                    }
                    if store.recordings.isEmpty && !store.isLoading && store.errorMessage == nil {
                        Text(verbatim: "还没有已上传的录音。录完音并上传成功后会显示在这里。")
                            .scaledFont(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(16)
                            .conduitGlassControl(cornerRadius: 16, interactive: false)
                    }
                    if filtered.isEmpty && !store.recordings.isEmpty && !query.isEmpty {
                        Text(verbatim: "没有匹配「\(query)」的录音。")
                            .scaledFont(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)
                    }
                    ForEach(filtered) { recording in
                        NavigationLink {
                            RBRecordingDetailView(recording: recording)
                        } label: {
                            RBRecordingListRow(recording: recording)
                        }
                        .buttonStyle(PressableButtonStyle())
                        .accessibilityIdentifier("recording.library.item")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 56)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .navigationTitle(Text(verbatim: "最近录音"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await store.refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(Text(verbatim: "刷新"))
                .accessibilityIdentifier("recording.library.refresh")
            }
        }
        .task { await store.refresh() }
    }
}

private struct RBRecordingListRow: View {
    let recording: RBLibraryRecording

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: recording.displayTitle)
                    .scaledFont(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Text(verbatim: recording.statusText)
                    .scaledFont(.caption.weight(.medium))
                    .foregroundStyle(recording.status == "summarized" ? Color.green : Color.secondary)
            }
            HStack(spacing: 10) {
                Label(recording.durationText, systemImage: "clock")
                Label(Self.dateFormatter.string(from: recording.date), systemImage: "calendar")
                if let category = recording.category, !category.isEmpty {
                    Label(category, systemImage: "tag")
                }
            }
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            if let summary = recording.summary, !summary.isEmpty {
                Text(verbatim: summary)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            } else if let error = recording.errorText {
                Text(verbatim: error)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 20)
    }
}

/// 详情：播放（经代理）、转写原文、整理稿、改名与永久删除。
struct RBRecordingDetailView: View {
    let recording: RBLibraryRecording

    @ObservedObject private var store = RBRecordingLibraryStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var detail: RBLibraryRecording?
    @State private var transcript: String?
    @State private var note: String?
    @State private var errorMessage: String?
    @State private var isLoading = false
    @State private var hasLoadedOnce = false
    @State private var titleDraft = ""
    @State private var showingRename = false
    @State private var showingDelete = false
    @State private var player: AVPlayer?
    @State private var isPlaying = false
    @State private var playbackError: String?

    private var current: RBLibraryRecording { detail ?? recording }

    var body: some View {
        ZStack {
            ConduitBackdrop(drifts: false)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerCard
                    playbackCard
                    if let errorMessage {
                        Text(verbatim: errorMessage)
                            .scaledFont(.footnote)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .conduitGlassControl(cornerRadius: 16, interactive: false)
                            .accessibilityIdentifier("recording.detail.error")
                    }
                    sectionCard(title: "转写原文", symbol: "text.alignleft", identifier: "recording.detail.transcript", text: transcript, empty: current.isProcessing ? "正在转写，稍后自动刷新…" : "还没有转写原文。")
                    sectionCard(title: "整理笔记", symbol: "doc.richtext", identifier: "recording.detail.note", text: note ?? current.summary, empty: current.isProcessing ? "正在整理，稍后自动刷新…" : "还没有整理稿。")
                    if current.isProcessing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(verbatim: "服务端仍在处理这条录音，页面会自动刷新。")
                                .scaledFont(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 56)
            }
        }
        .navigationTitle(Text(verbatim: "录音详情"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    Task { await loadOnce() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(Text(verbatim: "刷新"))
                .accessibilityIdentifier("recording.detail.refresh")
                Button("重命名") {
                    titleDraft = current.displayTitle
                    showingRename = true
                }
                .accessibilityIdentifier("recording.detail.rename")
                Menu {
                    Button(role: .destructive) {
                        showingDelete = true
                    } label: {
                        Label("永久删除", systemImage: "trash")
                    }
                    .accessibilityIdentifier("recording.detail.delete")
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel(Text(verbatim: "更多"))
            }
        }
        .alert("重命名录音", isPresented: $showingRename) {
            TextField("标题", text: $titleDraft)
                .accessibilityIdentifier("recording.detail.renameField")
            Button("取消", role: .cancel) {}
            Button("保存") { Task { await rename() } }
        } message: {
            Text(verbatim: "输入新的标题")
        }
        .confirmationDialog("删除这条录音？", isPresented: $showingDelete, titleVisibility: .visible) {
            Button("永久删除", role: .destructive) { Task { await deletePermanent() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text(verbatim: "永久删除会同时删除 Mac 上的 meta、转写、整理稿与音频，无法恢复。")
        }
        .task { await loadAndPoll() }
        .onDisappear {
            player?.pause()
            isPlaying = false
        }
    }

    private var headerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: current.displayTitle)
                .scaledFont(.title3.weight(.semibold))
                .accessibilityIdentifier("recording.detail.title")
            HStack(spacing: 10) {
                Label(current.durationText, systemImage: "clock")
                Label(current.statusText, systemImage: "checkmark.circle")
                if let category = current.category, !category.isEmpty {
                    Label(category, systemImage: "tag")
                }
            }
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            if let tags = current.tags, !tags.isEmpty {
                Text(verbatim: tags.map { "#\($0)" }.joined(separator: " "))
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
            if let error = current.errorText {
                Text(verbatim: error)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
            }
            Text(verbatim: "ID：\(current.id)")
                .scaledFont(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 20, interactive: false)
    }

    private var playbackCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                togglePlayback()
            } label: {
                Label(isPlaying ? "暂停" : "播放录音", systemImage: isPlaying ? "pause.fill" : "play.fill")
                    .scaledFont(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 16)
            .accessibilityIdentifier("recording.detail.play")
            if let playbackError {
                Text(verbatim: playbackError)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("recording.detail.playbackError")
            }
            Text(verbatim: "音频经 Hermes 代理流式播放（不直连 Mac）。")
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 20, interactive: false)
    }

    private func sectionCard(title: String, symbol: String, identifier: String, text: String?, empty: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol)
                .scaledFont(.subheadline.weight(.semibold))
            if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(verbatim: text)
                    .scaledFont(.footnote)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier(identifier + ".content")
            } else {
                Text(verbatim: empty)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 20, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func loadAndPoll() async {
        for attempt in 0..<20 {
            await loadOnce()
            if Task.isCancelled { return }
            guard let detail else { return }
            let ready = !detail.isProcessing && (transcript != nil || note != nil || detail.errorText != nil)
            if ready || attempt == 19 { return }
            try? await Task.sleep(for: .seconds(3))
        }
    }

    private func loadOnce() async {
        isLoading = true
        defer { isLoading = false }
        do {
            let fresh = try await RBRecordingLibraryAPI.detail(id: recording.id)
            detail = fresh
            store.replace(fresh)
            transcript = try await RBRecordingLibraryAPI.text(id: recording.id, kind: "transcript")
            note = try await RBRecordingLibraryAPI.text(id: recording.id, kind: "note")
            errorMessage = nil
            hasLoadedOnce = true
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func rename() async {
        do {
            let updated = try await RBRecordingLibraryAPI.updateTitle(id: recording.id, title: titleDraft)
            detail = updated
            store.replace(updated)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deletePermanent() async {
        do {
            try await RBRecordingLibraryAPI.delete(id: recording.id, permanent: true)
            player?.pause()
            isPlaying = false
            store.remove(id: recording.id)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func togglePlayback() {
        playbackError = nil
        if isPlaying {
            player?.pause()
            isPlaying = false
            return
        }
        if player == nil {
            do {
                let audio = try RBRecordingLibraryAPI.audioRequest(id: recording.id)
                let asset = AVURLAsset(
                    url: audio.url,
                    options: ["AVURLAssetHTTPHeaderFieldsKey": audio.headers]
                )
                let item = AVPlayerItem(asset: asset)
                let newPlayer = AVPlayer(playerItem: item)
                player = newPlayer
                NotificationCenter.default.addObserver(
                    forName: .AVPlayerItemDidPlayToEndTime,
                    object: item,
                    queue: .main
                ) { _ in
                    Task { @MainActor in
                        isPlaying = false
                    }
                }
            } catch {
                playbackError = error.localizedDescription
                return
            }
        }
        player?.play()
        isPlaying = true
    }
}
