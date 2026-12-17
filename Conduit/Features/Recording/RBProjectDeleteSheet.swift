//
//  RBProjectDeleteSheet.swift
//  Conduit
//
//  屏 26「删除项目确认」：归档 vs 删除语义说明。
//  默认 DELETE projects/{id}?force=0；遇 409 project_not_empty 提示有挂载录音，
//  并提供强制删除（force=1）/ 取消；也支持 POST brain/projects/{id}/archive。
//  任何方式都不删除录音本身。
//

import SwiftUI

struct RBProjectDeleteSheet: View {
    private let project: RBProjectSummary?
    private let onCancel: (() -> Void)?
    private let onDeleted: ((RBProjectDeleteResult) -> Void)?
    private let onArchived: ((String) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var isWorking = false
    @State private var errorText: String?
    @State private var needsForce = false
    @State private var confirmingForce = false

    init(
        project: RBProjectSummary? = nil,
        onCancel: (() -> Void)? = nil,
        onDeleted: ((RBProjectDeleteResult) -> Void)? = nil,
        onArchived: ((String) -> Void)? = nil
    ) {
        self.project = project
        self.onCancel = onCancel
        self.onDeleted = onDeleted
        self.onArchived = onArchived
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(spacing: 0) {
                header
                if let project {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            targetCard(project)
                            semanticsCard
                            if let errorText {
                                errorCard(errorText)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 12)
                        .padding(.bottom, 24)
                    }
                    footer(project)
                } else {
                    Spacer(minLength: 0)
                    RBStateView(
                        kind: .empty,
                        title: "没有可操作的项目",
                        message: "先回到项目列表，选一个项目再进来。",
                        identifier: "rb.project26.empty"
                    )
                    .padding(.horizontal, 16)
                    Spacer(minLength: 0)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.26")
        .interactiveDismissDisabled(isWorking)
        .confirmationDialog(
            Text(verbatim: "彻底删除项目？"),
            isPresented: $confirmingForce,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                performDelete(force: true)
            } label: {
                Text(verbatim: "彻底删除")
            }
            Button(role: .cancel) {
            } label: {
                Text(verbatim: "取消")
            }
        } message: {
            Text(verbatim: "会先解除全部录音的归属，再把项目与它的待办归属一起清掉；录音、转写、原话、待办本身都不删。")
        }
    }

    // MARK: - 头部

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "删除项目")
                    .scaledFont(.headline)
                if project != nil {
                    Text(verbatim: "先看清归档与删除的区别，再决定。")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button {
                cancel()
            } label: {
                Text(verbatim: "关闭")
                    .scaledFont(.footnote.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 32)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 16)
            .disabled(isWorking)
            .accessibilityIdentifier("rb.project26.close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    // MARK: - 内容卡片

    private func targetCard(_ project: RBProjectSummary) -> some View {
        RBCardBox(padding: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: "要处理的是")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                Text(verbatim: project.name.isEmpty ? "（未命名）" : project.name)
                    .scaledFont(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: metaLine(project))
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityIdentifier("rb.project26.target")
    }

    private var semanticsCard: some View {
        RBCardBox(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: "归档与删除的区别")
                    .scaledFont(.subheadline.weight(.semibold))
                bullet("归档：项目移到「已归档」，事项、挂载录音与目标都保留，随时能恢复。")
                bullet("删除项目，保留录音：只移除项目容器；若项目里还有挂载录音，服务端会返回 409 project_not_empty 并提示。")
                bullet("彻底删除项目：先解除全部录音归属，再移除项目；项目下的待办归属一起解开。")
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.green)
                    Text(verbatim: "无论哪种方式，录音、转写、原话和待办本身都还在，不会被删。")
                        .scaledFont(.footnote)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.green.opacity(0.10))
                )
            }
        }
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(Color.secondary)
                .frame(width: 4, height: 4)
                .padding(.top, 6)
            Text(verbatim: text)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    private func errorCard(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.orange)
                Text(verbatim: text)
                    .scaledFont(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.project26.error")
    }

    // MARK: - 底部动作

    private func footer(_ project: RBProjectSummary) -> some View {
        VStack(spacing: 0) {
            Divider()
            VStack(spacing: 8) {
                if needsForce {
                    footerButton(
                        title: "强制删除项目（保留录音）",
                        foreground: .white,
                        background: .red,
                        height: 46,
                        identifier: "rb.project26.forceConfirm"
                    ) {
                        performDelete(force: true)
                    }
                    if !project.rbIsArchived {
                        footerButton(
                            title: "改用归档，之后还能恢复",
                            foreground: Color.conduitAccent,
                            background: nil,
                            height: 42,
                            identifier: "rb.project26.archive"
                        ) {
                            archive(project)
                        }
                    }
                    footerButton(
                        title: "取消",
                        foreground: .secondary,
                        background: nil,
                        height: 42,
                        identifier: "rb.project26.cancel"
                    ) {
                        cancel()
                    }
                } else {
                    footerButton(
                        title: "删除项目，保留录音",
                        foreground: .white,
                        background: .red,
                        height: 46,
                        identifier: "rb.project26.confirm"
                    ) {
                        performDelete(force: false)
                    }
                    footerButton(
                        title: "彻底删除项目",
                        foreground: .red,
                        background: nil,
                        bordered: true,
                        height: 42,
                        identifier: "rb.project26.force"
                    ) {
                        confirmingForce = true
                    }
                    if !project.rbIsArchived {
                        footerButton(
                            title: "改用归档，之后还能恢复",
                            foreground: Color.conduitAccent,
                            background: nil,
                            height: 42,
                            identifier: "rb.project26.archive"
                        ) {
                            archive(project)
                        }
                    }
                    footerButton(
                        title: "取消",
                        foreground: .secondary,
                        background: nil,
                        height: 42,
                        identifier: "rb.project26.cancel"
                    ) {
                        cancel()
                    }
                }
                if isWorking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(verbatim: "处理中…")
                            .scaledFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text(verbatim: "删除项目不可撤销；归档不占焦点，随时能恢复。")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(.ultraThinMaterial)
    }

    private func footerButton(
        title: String,
        foreground: Color,
        background: Color?,
        bordered: Bool = false,
        height: CGFloat,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .scaledFont(.subheadline.weight(.semibold))
                .foregroundStyle(foreground)
                .frame(maxWidth: .infinity)
                .frame(minHeight: height)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(background ?? Color.primary.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(bordered ? Color.red.opacity(0.45) : Color.clear, lineWidth: 1)
                )
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(isWorking)
        .opacity(isWorking ? 0.55 : 1)
        .accessibilityIdentifier(identifier)
    }

    // MARK: - 动作

    private func cancel() {
        if let onCancel {
            onCancel()
        } else {
            dismiss()
        }
    }

    private func performDelete(force: Bool) {
        guard !isWorking, let project else { return }
        Task { @MainActor in await delete(project, force: force) }
    }

    private func delete(_ project: RBProjectSummary, force: Bool) async {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        do {
            let result = try await RBProjectAPI.deleteProject(id: project.id, force: force)
            if let onDeleted {
                onDeleted(result)
            } else {
                dismiss()
            }
        } catch is CancellationError {
            return
        } catch {
            if let api = error as? RBAPIError, api.statusCode == 409 {
                needsForce = true
                let count = project.counts.records
                let head = count > 0
                    ? "项目里还有 \(count) 条挂载录音，不能直接删除。"
                    : "项目里还有挂载录音，不能直接删除。"
                errorText = head + "可以改用「强制删除项目」（先解除全部录音归属再删项目，录音本身不删），或改用归档，或取消。"
            } else {
                errorText = RBProjectErrorText.message(for: error)
            }
        }
    }

    private func archive(_ project: RBProjectSummary) {
        guard !isWorking else { return }
        Task { @MainActor in await performArchive(project) }
    }

    private func performArchive(_ project: RBProjectSummary) async {
        guard !isWorking else { return }
        isWorking = true
        errorText = nil
        defer { isWorking = false }
        do {
            _ = try await RBProjectAPI.archiveProject(id: project.id)
            if let onArchived {
                onArchived(project.name)
            } else {
                dismiss()
            }
        } catch is CancellationError {
            return
        } catch {
            errorText = RBProjectErrorText.message(for: error)
        }
    }

    private func metaLine(_ project: RBProjectSummary) -> String {
        var parts: [String] = []
        if let created = project.createdAt {
            parts.append("\(RBDate.monthDayFormatter.string(from: created)) 建的")
        }
        parts.append("\(project.counts.records) 条录音")
        parts.append("\(project.counts.todoCount) 件待办")
        if let last = project.rbRecentActivityAt {
            parts.append("最后动过 \(RBDate.monthDayFormatter.string(from: last))")
        }
        return parts.joined(separator: " · ")
    }
}
