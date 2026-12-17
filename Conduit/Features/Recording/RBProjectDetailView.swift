//
//  RBProjectDetailView.swift
//  Conduit
//
//  屏 15「项目详情」：信息卡 / 事项（待办·全部，完成·恢复·改期）/
//  挂载录音（打开录音详情、卸载）/ 深聊 / 编辑·重命名·挂载·暂停·归档·删除。
//

import SwiftUI

struct RBProjectDetailView: View {
    let projectId: String

    @Environment(\.dismiss) private var dismiss
    @State private var detail: RBProjectDetail?
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var actionError: String?
    @State private var noticeText: String?
    @State private var hasLoadedOnce = false
    @State private var itemScope: RBProjectItemScope = .todo
    @State private var busyItemId: String?
    @State private var busyAction = false
    @State private var unmountingId: String?
    @State private var showingMount = false
    @State private var editTarget: RBProjectSummary?
    @State private var deleteTarget: RBProjectSummary?
    @State private var pendingDelete: RBProjectSummary?
    @State private var recordTarget: RBProjectRecordingTarget?
    @State private var showingRename = false
    @State private var renameDraft = ""
    @State private var showingPauseConfirm = false
    @State private var showingArchiveConfirm = false

    private enum RBProjectItemScope: String, Hashable {
        case todo
        case all
    }

    private var trimmedId: String {
        projectId.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var currentProject: RBProjectSummary? {
        detail?.project
    }

    private var renamePlaceholder: String { "输入新的项目名称" }

    var body: some View {
        RBPageScaffold {
            VStack(alignment: .leading, spacing: 12) {
                content
            }
        }
        .navigationTitle(Text(verbatim: navTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { @MainActor in await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
                .accessibilityLabel(Text(verbatim: "刷新"))
                .accessibilityIdentifier("rb.project15.refresh")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.15")
        .task {
            if detail == nil { await load() }
        }
        .refreshable { await load() }
        .sheet(isPresented: $showingMount) {
            if let project = currentProject {
                RBProjectMountSheet(
                    projectId: trimmedId,
                    projectName: project.name,
                    alreadyMountedIds: Set((detail?.records ?? []).map { $0.recId.lowercased() }),
                    onClose: { showingMount = false },
                    onMounted: { recording in
                        showingMount = false
                        noticeText = "已挂载「\(recording.displayTitle)」"
                        Task { @MainActor in await load() }
                    }
                )
            }
        }
        .sheet(item: $editTarget, onDismiss: reopenDeleteIfNeeded) { project in
            RBProjectEditView(
                project: project,
                onCancel: { editTarget = nil },
                onSaved: { name in
                    editTarget = nil
                    noticeText = "已保存「\(name)」"
                    Task { @MainActor in await load() }
                },
                onRequestDelete: { target in
                    pendingDelete = target
                    editTarget = nil
                }
            )
        }
        .sheet(item: $deleteTarget, onDismiss: reopenDeleteIfNeeded) { project in
            RBProjectDeleteSheet(
                project: project,
                onCancel: { deleteTarget = nil },
                onDeleted: { _ in
                    deleteTarget = nil
                    dismiss()
                },
                onArchived: { name in
                    deleteTarget = nil
                    noticeText = "已归档「\(name)」，随时能恢复"
                    Task { @MainActor in await load() }
                }
            )
        }
        .sheet(item: $recordTarget) { target in
            RBProjectRecordingDetailSheet(recId: target.recId, title: target.title)
        }
        .alert(Text(verbatim: "重命名项目"), isPresented: $showingRename) {
            TextField(renamePlaceholder, text: $renameDraft)
                .accessibilityIdentifier("rb.project15.renameField")
            Button(role: .cancel) {
            } label: {
                Text(verbatim: "取消")
            }
            Button {
                Task { @MainActor in await submitRename() }
            } label: {
                Text(verbatim: "保存")
            }
        } message: {
            Text(verbatim: "只改显示名，项目 id、挂载录音与事项归属都不变。")
        }
        .confirmationDialog(
            Text(verbatim: "暂停这个项目？"),
            isPresented: $showingPauseConfirm,
            titleVisibility: .visible
        ) {
            Button(role: .destructive) {
                Task { @MainActor in await setPaused(true) }
            } label: {
                Text(verbatim: "暂停项目")
            }
            Button(role: .cancel) {
            } label: {
                Text(verbatim: "取消")
            }
        } message: {
            Text(verbatim: "暂停后仍保留全部事项与录音，只是不再出现在工作台焦点里。")
        }
        .confirmationDialog(
            Text(verbatim: "归档这个项目？"),
            isPresented: $showingArchiveConfirm,
            titleVisibility: .visible
        ) {
            Button {
                Task { @MainActor in await archiveProject() }
            } label: {
                Text(verbatim: "归档项目")
            }
            Button(role: .cancel) {
            } label: {
                Text(verbatim: "取消")
            }
        } message: {
            Text(verbatim: "归档后移到「已归档」，事项与挂载录音都保留，随时能恢复。")
        }
    }

    private var navTitle: String {
        if let name = currentProject?.name, !name.isEmpty { return name }
        return "项目详情"
    }

    // MARK: - 内容四态

    @ViewBuilder
    private var content: some View {
        if let detail {
            if let actionError {
                RBErrorBanner(
                    message: actionError,
                    onRetry: { Task { @MainActor in await load() } },
                    identifier: "rb.project15.error"
                )
            } else if let errorText {
                RBErrorBanner(
                    message: errorText,
                    onRetry: { Task { @MainActor in await load() } },
                    identifier: "rb.project15.refreshError"
                )
            }
            if let noticeText {
                Text(verbatim: noticeText)
                    .scaledFont(.caption.weight(.semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .accessibilityIdentifier("rb.project15.notice")
            }
            infoCard(detail)
            itemsSection(detail)
            recordsSection(detail)
            conversationsSection(detail)
            manageCard(detail)
        } else if isLoading || !hasLoadedOnce {
            RBStateView(kind: .loading, title: "正在加载项目…", identifier: "rb.project15.loading")
        } else {
            RBStateView(
                kind: .error,
                title: "没能打开这个项目",
                message: errorText ?? "项目不存在或已被删除。",
                actionTitle: "重试",
                action: { Task { @MainActor in await load() } },
                identifier: "rb.project15.loadError"
            )
        }
    }

    // MARK: - 项目信息卡

    private func infoCard(_ detail: RBProjectDetail) -> some View {
        let project = detail.project
        return RBCardBox(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    RBBadgeView(text: project.rbStatusText, tint: statusTint(project))
                    if let category = project.category, !category.isEmpty {
                        RBBadgeView(text: category, tint: .secondary)
                    }
                    Spacer(minLength: 4)
                    if project.counts.itemOverdue > 0 {
                        RBBadgeView(text: "逾期 \(project.counts.itemOverdue)", tint: .orange)
                    }
                }
                Text(verbatim: project.name.isEmpty ? "（未命名项目）" : project.name)
                    .scaledFont(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("rb.project15.name")
                if let goal = project.rbGoalText {
                    Text(verbatim: "目标：\(goal)")
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let next = project.rbNextActionText {
                    Text(verbatim: "下一步：\(next)")
                        .scaledFont(.footnote.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Divider()
                HStack(alignment: .top, spacing: 10) {
                    infoStat(value: "\(detail.recordsCount)", label: "段录音")
                    infoStat(
                        value: "\(detail.todoCount)",
                        label: "件待办",
                        tint: detail.todoCount > 0 ? Color.conduitAccent : Color.primary
                    )
                    infoStat(value: "\(detail.conversations.count)", label: "段深聊")
                    infoStat(value: recentText(project), label: "最近更新")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.project15.info")
    }

    private func infoStat(value: String, label: String, tint: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: value)
                .scaledFont(.subheadline.weight(.semibold).monospacedDigit())
                .foregroundStyle(tint)
            Text(verbatim: label)
                .scaledFont(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func statusTint(_ project: RBProjectSummary) -> Color {
        if project.rbIsArchived || project.rbIsClosed { return .secondary }
        if project.rbIsPaused || project.counts.itemOverdue > 0 { return .orange }
        return .conduitAccent
    }

    private func recentText(_ project: RBProjectSummary) -> String {
        RBProjectFormat.activityDay(project.rbRecentActivityAt) ?? "—"
    }

    // MARK: - 事项

    private func itemsSection(_ detail: RBProjectDetail) -> some View {
        let allItems = detail.sortedItems
        let todoItems = allItems.filter { $0.isActionable }
        let visible = itemScope == .todo ? todoItems : allItems
        return VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "事项", trailing: "\(visible.count) 条")
            RBSegmentedChoice(
                items: [(RBProjectItemScope.todo, "待办"), (RBProjectItemScope.all, "全部")],
                selection: $itemScope,
                identifier: "rb.project15.items.scope"
            )
            .frame(maxWidth: 190)
            if visible.isEmpty {
                if allItems.isEmpty {
                    Text(verbatim: "这个项目还没有事项；挂载一条录音后，事项会跟着出现。")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                } else if itemScope == .todo {
                    Button {
                        itemScope = .all
                    } label: {
                        Text(verbatim: "没有待办事项，切到「全部」查看记录 ›")
                            .scaledFont(.caption)
                            .foregroundStyle(Color.conduitAccent)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("rb.project15.items.emptyHint")
                } else {
                    Text(verbatim: "没有事项。")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                }
            } else {
                RBCardBox(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { index, item in
                            if index > 0 {
                                Divider().padding(.leading, 40)
                            }
                            itemRow(item)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("rb.project15.items")
            }
        }
    }

    private func itemRow(_ item: RBBrainItem) -> some View {
        let canToggle = item.todo != false || item.isDone || item.status == "doing"
        return HStack(alignment: .top, spacing: 10) {
            if canToggle {
                Button {
                    toggle(item)
                } label: {
                    Image(systemName: item.isDone
                          ? "checkmark.circle.fill"
                          : (item.status == "doing" ? "circle.lefthalf.filled" : "circle"))
                        .font(.system(size: 20))
                        .foregroundStyle(item.isDone
                                         ? Color.green
                                         : (item.rbIsOverdue() ? Color.red : Color.secondary))
                        .frame(width: 28, height: 28, alignment: .leading)
                }
                .buttonStyle(.plain)
                .disabled(busyItemId != nil)
                .accessibilityLabel(Text(verbatim: item.isDone ? "标为未完成" : "标为完成"))
                .accessibilityIdentifier("rb.project15.itemToggle.\(item.id)")
            } else {
                Image(systemName: "circle.dotted")
                    .font(.system(size: 20))
                    .foregroundStyle(Color.secondary.opacity(0.5))
                    .frame(width: 28, height: 28, alignment: .leading)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: item.title.isEmpty ? "（无标题）" : item.title)
                        .scaledFont(item.isDone ? .footnote : .subheadline.weight(.semibold))
                        .foregroundStyle(item.isDone ? Color.secondary : Color.primary)
                        .strikethrough(item.isDone, color: .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.isDuplicate {
                        RBBadgeView(text: "已合并", tint: .secondary)
                    }
                    if item.isSuperseded {
                        RBBadgeView(text: "已替换", tint: .secondary)
                    }
                }
                HStack(spacing: 8) {
                    Text(verbatim: item.rbTypeName)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                    if let due = item.rbDueText {
                        let overdue = item.rbIsOverdue()
                        Text(verbatim: overdue ? "已逾期 · \(due)" : due)
                            .scaledFont(.caption.weight(.semibold))
                            .foregroundStyle(overdue ? Color.red : Color.secondary)
                    }
                    if item.status == "doing" {
                        Text(verbatim: "进行中")
                            .scaledFont(.caption.weight(.semibold))
                            .foregroundStyle(Color.conduitAccent)
                    }
                    if let recTitle = item.recTitle, !recTitle.isEmpty {
                        Text(verbatim: recTitle)
                            .scaledFont(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            if item.isDone {
                Text(verbatim: "已完成")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .opacity(busyItemId == item.id ? 0.55 : 1)
        .contextMenu {
            if canToggle {
                Button {
                    toggle(item)
                } label: {
                    Label {
                        Text(verbatim: item.isDone ? "恢复为待办" : "标为完成")
                    } icon: {
                        Image(systemName: item.isDone ? "arrow.uturn.backward.circle" : "checkmark.circle")
                    }
                }
            }
            Button {
                reschedule(item, toTomorrow: true)
            } label: {
                Label {
                    Text(verbatim: "改期到明天")
                } icon: {
                    Image(systemName: "calendar.badge.plus")
                }
            }
            if item.due != nil || item.dueAt != nil {
                Button {
                    reschedule(item, toTomorrow: false)
                } label: {
                    Label {
                        Text(verbatim: "清除截止时间")
                    } icon: {
                        Image(systemName: "calendar.badge.minus")
                    }
                }
            }
            Button {
                moveToTop(item)
            } label: {
                Label {
                    Text(verbatim: "置顶")
                } icon: {
                    Image(systemName: "arrow.up.to.line")
                }
            }
        }
    }

    // MARK: - 挂载录音

    private func recordsSection(_ detail: RBProjectDetail) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "挂载录音")
                    .scaledFont(.subheadline.weight(.semibold))
                if !detail.records.isEmpty {
                    Text(verbatim: "\(detail.records.count) 条")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button {
                    showingMount = true
                } label: {
                    Text(verbatim: "挂载…")
                        .scaledFont(.caption.weight(.semibold))
                        .foregroundStyle(Color.conduitAccent)
                        .padding(.horizontal, 8)
                        .frame(minHeight: 30)
                }
                .buttonStyle(PressableButtonStyle())
                .conduitGlassControl(cornerRadius: 14)
                .accessibilityIdentifier("rb.project15.mount")
            }
            if detail.records.isEmpty {
                Button {
                    showingMount = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.conduitAccent)
                        Text(verbatim: "还没有挂载录音，点这里从服务端挑一条")
                            .scaledFont(.footnote)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .conduitGlassControl(cornerRadius: 16)
                }
                .buttonStyle(PressableButtonStyle())
                .accessibilityIdentifier("rb.project15.mountEmpty")
            } else {
                RBCardBox(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(detail.records.enumerated()), id: \.element.id) { index, record in
                            if index > 0 {
                                Divider().padding(.leading, 12)
                            }
                            recordRow(record)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("rb.project15.records")
            }
        }
    }

    private func recordRow(_ record: RBProjectRecordBrief) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                recordTarget = RBProjectRecordingTarget(brief: record)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: record.rbTitleText)
                        .scaledFont(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        if let recordedAt = record.recordedAt {
                            Text(verbatim: RBUI.dateText(recordedAt))
                                .scaledFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text(verbatim: record.durationText)
                            .scaledFont(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if record.hasNote {
                            RBBadgeView(text: "笔记", tint: .secondary)
                        }
                        if record.hasConversation {
                            RBBadgeView(text: "深聊", tint: .secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(unmountingId != nil)
            .accessibilityIdentifier("rb.project15.record.\(record.recId)")
            if unmountingId == record.recId {
                ProgressView().controlSize(.small)
            } else {
                Button {
                    unmount(record)
                } label: {
                    Image(systemName: "minus.circle")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.red.opacity(0.85))
                        .frame(width: 34, height: 34)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(unmountingId != nil)
                .accessibilityLabel(Text(verbatim: "从项目卸载"))
                .accessibilityIdentifier("rb.project15.unmount.\(record.recId)")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .opacity(unmountingId == record.recId ? 0.55 : 1)
        .contextMenu {
            Button(role: .destructive) {
                unmount(record)
            } label: {
                Label {
                    Text(verbatim: "从项目卸载")
                } icon: {
                    Image(systemName: "minus.circle")
                }
            }
        }
    }

    // MARK: - 深聊

    @ViewBuilder
    private func conversationsSection(_ detail: RBProjectDetail) -> some View {
        if !detail.conversations.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                RBSectionHeader(title: "深聊", trailing: "\(detail.conversations.count) 段")
                RBCardBox(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(detail.conversations.enumerated()), id: \.element.id) { index, conversation in
                            if index > 0 {
                                Divider().padding(.leading, 12)
                            }
                            conversationRow(conversation)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("rb.project15.conversations")
            }
        }
    }

    private func conversationRow(_ conversation: RBProjectConversation) -> some View {
        let target = RBProjectRecordingTarget(conversation: conversation)
        return Button {
            if !conversation.recId.isEmpty {
                recordTarget = target
            }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: conversation.rbTitleText)
                        .scaledFont(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    HStack(spacing: 8) {
                        Text(verbatim: "\(conversation.messageCount) 条消息")
                            .scaledFont(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if conversation.turns > 0 {
                            Text(verbatim: "\(conversation.turns) 轮")
                                .scaledFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let last = conversation.lastMessageAt {
                            Text(verbatim: RBUI.dateText(last))
                                .scaledFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if conversation.pending {
                            RBBadgeView(text: "待处理", tint: .orange)
                        }
                    }
                }
                Spacer(minLength: 8)
                if !conversation.recId.isEmpty {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(conversation.recId.isEmpty)
        .accessibilityIdentifier("rb.project15.conversation.\(conversation.recId)")
    }

    // MARK: - 项目管理

    private func manageCard(_ detail: RBProjectDetail) -> some View {
        let project = detail.project
        return VStack(alignment: .leading, spacing: 8) {
            RBSectionHeader(title: "项目管理")
            RBCardBox(padding: 0) {
                VStack(spacing: 0) {
                    manageRow(
                        icon: "square.and.pencil",
                        title: "编辑项目…",
                        subtitle: "改名、改分类、目标、下一步与状态",
                        identifier: "rb.project15.edit"
                    ) {
                        editTarget = project
                    }
                    rowDivider
                    manageRow(
                        icon: "pencil",
                        title: "重命名项目…",
                        subtitle: "只改显示名，项目 id 与归属不变",
                        identifier: "rb.project15.rename"
                    ) {
                        renameDraft = project.name
                        showingRename = true
                    }
                    rowDivider
                    manageRow(
                        icon: "tray.and.arrow.down",
                        title: "挂载录音…",
                        subtitle: "把服务端已有录音挂到这个项目下",
                        identifier: "rb.project15.mountManage"
                    ) {
                        showingMount = true
                    }
                    if !project.rbIsArchived {
                        rowDivider
                        manageRow(
                            icon: project.rbIsPaused ? "play.circle" : "pause.circle",
                            title: project.rbIsPaused ? "恢复项目" : "暂停项目",
                            subtitle: project.rbIsPaused
                                ? "重新出现在工作台焦点里"
                                : "保留事项与录音，只是不再出现在焦点里",
                            identifier: "rb.project15.pauseResume"
                        ) {
                            if project.rbIsPaused {
                                Task { @MainActor in await setPaused(false) }
                            } else {
                                showingPauseConfirm = true
                            }
                        }
                    }
                    rowDivider
                    manageRow(
                        icon: project.rbIsArchived ? "arrow.uturn.backward.circle" : "archivebox",
                        title: project.rbIsArchived ? "恢复项目" : "归档项目",
                        subtitle: project.rbIsArchived
                            ? "恢复到进行中，重新出现在列表与工作台"
                            : "收进「已归档」，不再出现在列表里，随时能恢复",
                        identifier: "rb.project15.archiveRestore"
                    ) {
                        if project.rbIsArchived {
                            Task { @MainActor in await restoreProject() }
                        } else {
                            showingArchiveConfirm = true
                        }
                    }
                    rowDivider
                    manageRow(
                        icon: "trash",
                        title: "删除项目…",
                        subtitle: "删除只解除项目容器与归属，录音本身不删",
                        tint: .red,
                        identifier: "rb.project15.delete"
                    ) {
                        deleteTarget = project
                    }
                }
            }
        }
    }

    private func manageRow(
        icon: String,
        title: String,
        subtitle: String,
        tint: Color? = nil,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        let fg = tint ?? Color.primary
        return Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint ?? Color.secondary)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title)
                        .scaledFont(.subheadline)
                        .foregroundStyle(fg)
                    Text(verbatim: subtitle)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(busyAction)
        .accessibilityIdentifier(identifier)
    }

    private var rowDivider: some View {
        Divider().padding(.leading, 12)
    }

    // MARK: - 动作

    private func reopenDeleteIfNeeded() {
        guard let target = pendingDelete else { return }
        pendingDelete = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            deleteTarget = target
        }
    }

    private func load() async {
        if isLoading { return }
        guard !trimmedId.isEmpty else {
            errorText = "没有指定要打开的项目。"
            hasLoadedOnce = true
            return
        }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await RBProjectAPI.projectDetail(id: trimmedId, includeAll: true)
            detail = result
            errorText = nil
            actionError = nil
            hasLoadedOnce = true
        } catch is CancellationError {
            return
        } catch {
            hasLoadedOnce = true
            errorText = RBProjectErrorText.message(for: error)
        }
    }

    private func applyUpdatedItem(_ item: RBBrainItem) {
        guard var current = detail else { return }
        if let index = current.items.firstIndex(where: { $0.id == item.id }) {
            current.items[index] = item
        } else {
            current.items.append(item)
        }
        detail = current
    }

    private func toggle(_ item: RBBrainItem) {
        guard busyItemId == nil else { return }
        let next = item.isActive ? "done" : "open"
        busyItemId = item.id
        actionError = nil
        Task { @MainActor in
            defer { busyItemId = nil }
            do {
                let updated = try await RBProjectAPI.patchItem(id: item.id, status: next)
                applyUpdatedItem(updated)
                noticeText = next == "done" ? "已标记完成" : "已恢复为待办"
                await load()
            } catch is CancellationError {
            } catch {
                actionError = RBProjectErrorText.message(for: error)
            }
        }
    }

    private func reschedule(_ item: RBBrainItem, toTomorrow: Bool) {
        guard busyItemId == nil else { return }
        busyItemId = item.id
        actionError = nil
        Task { @MainActor in
            defer { busyItemId = nil }
            do {
                let updated: RBBrainItem
                if toTomorrow {
                    updated = try await RBProjectAPI.patchItem(
                        id: item.id,
                        due: RBProjectFormat.tomorrowKey(),
                        clearDueAt: true
                    )
                    noticeText = "已改期到明天"
                } else {
                    updated = try await RBProjectAPI.patchItem(id: item.id, clearDue: true)
                    noticeText = "已清除截止时间"
                }
                applyUpdatedItem(updated)
                await load()
            } catch is CancellationError {
            } catch {
                actionError = RBProjectErrorText.message(for: error)
            }
        }
    }

    private func moveToTop(_ item: RBBrainItem) {
        guard busyItemId == nil else { return }
        if item.order == 0 { return }
        busyItemId = item.id
        actionError = nil
        Task { @MainActor in
            defer { busyItemId = nil }
            do {
                let updated = try await RBProjectAPI.patchItem(id: item.id, order: 0)
                applyUpdatedItem(updated)
                noticeText = "已置顶"
                await load()
            } catch is CancellationError {
            } catch {
                actionError = RBProjectErrorText.message(for: error)
            }
        }
    }

    private func submitRename() async {
        guard let project = currentProject else { return }
        let newName = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !newName.isEmpty else {
            actionError = "项目名不能为空。"
            return
        }
        guard newName != project.name else {
            showingRename = false
            return
        }
        guard !busyAction else { return }
        busyAction = true
        actionError = nil
        defer { busyAction = false }
        do {
            _ = try await RBProjectAPI.renameProject(id: trimmedId, name: newName)
            noticeText = "已重命名为「\(newName)」"
            await load()
        } catch is CancellationError {
        } catch {
            actionError = RBProjectErrorText.message(for: error)
        }
    }

    private func setPaused(_ paused: Bool) async {
        guard !busyAction else { return }
        busyAction = true
        actionError = nil
        defer { busyAction = false }
        do {
            _ = try await RBProjectAPI.patchProject(
                id: trimmedId,
                status: paused ? "paused" : "active"
            )
            noticeText = paused ? "已暂停项目" : "已恢复项目"
            await load()
        } catch is CancellationError {
        } catch {
            actionError = RBProjectErrorText.message(for: error)
        }
    }

    private func archiveProject() async {
        guard !busyAction else { return }
        busyAction = true
        actionError = nil
        defer { busyAction = false }
        do {
            _ = try await RBProjectAPI.archiveProject(id: trimmedId)
            noticeText = "已归档项目，随时能恢复"
            await load()
        } catch is CancellationError {
        } catch {
            actionError = RBProjectErrorText.message(for: error)
        }
    }

    private func restoreProject() async {
        guard !busyAction else { return }
        busyAction = true
        actionError = nil
        defer { busyAction = false }
        do {
            _ = try await RBProjectAPI.restoreProject(id: trimmedId)
            noticeText = "已恢复项目"
            await load()
        } catch is CancellationError {
        } catch {
            actionError = RBProjectErrorText.message(for: error)
        }
    }

    private func unmount(_ record: RBProjectRecordBrief) {
        guard unmountingId == nil else { return }
        unmountingId = record.recId
        actionError = nil
        Task { @MainActor in
            defer { unmountingId = nil }
            do {
                try await RBProjectAPI.unmountRecording(
                    projectId: trimmedId,
                    recordingId: record.recId
                )
                noticeText = "已卸载录音，录音本身没删"
                await load()
            } catch is CancellationError {
            } catch {
                actionError = RBProjectErrorText.message(for: error)
            }
        }
    }
}

// MARK: - 挂载录音弹层

private struct RBProjectMountSheet: View {
    let projectId: String
    let projectName: String
    let alreadyMountedIds: Set<String>
    let onClose: () -> Void
    let onMounted: (RBLibraryRecording) -> Void

    @State private var recordings: [RBLibraryRecording] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var mountError: String?
    @State private var busyId: String?
    @State private var hasLoadedOnce = false
    @State private var query = ""

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(spacing: 0) {
                header
                RBInputField(
                    placeholder: "搜录音标题、分类",
                    text: $query,
                    identifier: "rb.project15.mount.search"
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                if let mountError {
                    RBErrorBanner(message: mountError, identifier: "rb.project15.mount.error")
                        .padding(.horizontal, 16)
                        .padding(.bottom, 8)
                }
                content
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .task {
            if !hasLoadedOnce { await load() }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "挂载录音")
                    .scaledFont(.headline)
                Text(verbatim: "把服务端已有录音挂到「\(projectName.isEmpty ? "这个项目" : projectName)」")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button {
                onClose()
            } label: {
                Text(verbatim: "关闭")
                    .scaledFont(.footnote.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 32)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 16)
            .disabled(busyId != nil)
            .accessibilityIdentifier("rb.project15.mount.close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var available: [RBLibraryRecording] {
        recordings.filter { !alreadyMountedIds.contains($0.id.lowercased()) }
    }

    private var candidates: [RBLibraryRecording] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return available }
        return available.filter { recording in
            recording.displayTitle.lowercased().contains(key)
                || (recording.category ?? "").lowercased().contains(key)
        }
    }

    @ViewBuilder
    private var content: some View {
        if recordings.isEmpty {
            if isLoading || (!hasLoadedOnce && errorText == nil) {
                RBStateView(kind: .loading, title: "正在读取服务端录音…", identifier: "rb.project15.mount.loading")
                    .padding(.horizontal, 16)
                Spacer(minLength: 0)
            } else if let errorText {
                RBStateView(
                    kind: .error,
                    title: "录音列表没读出来",
                    message: errorText,
                    actionTitle: "重试",
                    action: { Task { @MainActor in await load() } },
                    identifier: "rb.project15.mount.loadError"
                )
                .padding(.horizontal, 16)
                Spacer(minLength: 0)
            } else {
                RBStateView(
                    kind: .empty,
                    title: "没有可挂载的录音",
                    message: "服务端还没有已上传的录音。",
                    actionTitle: "刷新",
                    action: { Task { @MainActor in await load() } },
                    identifier: "rb.project15.mount.empty"
                )
                .padding(.horizontal, 16)
                Spacer(minLength: 0)
            }
        } else if available.isEmpty {
            RBStateView(
                kind: .empty,
                title: "没有可挂载的录音",
                message: "服务端已有录音都已经在这个项目里了。",
                actionTitle: "刷新",
                action: { Task { @MainActor in await load() } },
                identifier: "rb.project15.mount.empty"
            )
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        } else if candidates.isEmpty {
            RBStateView(
                kind: .empty,
                title: "没有匹配的录音",
                message: "换个关键词试试，或清空搜索。",
                actionTitle: "清空搜索",
                action: { query = "" },
                identifier: "rb.project15.mount.searchEmpty"
            )
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        } else {
            if let errorText {
                RBErrorBanner(
                    message: errorText,
                    onRetry: { Task { @MainActor in await load() } },
                    identifier: "rb.project15.mount.loadError"
                )
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { index, recording in
                        if index > 0 {
                            Divider().padding(.leading, 16)
                        }
                        candidateRow(recording)
                    }
                }
                .padding(.bottom, 24)
            }
        }
    }

    private func candidateRow(_ recording: RBLibraryRecording) -> some View {
        Button {
            mount(recording)
        } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: recording.displayTitle)
                        .scaledFont(.subheadline.weight(.semibold))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    HStack(spacing: 8) {
                        Text(verbatim: recording.durationText)
                            .scaledFont(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if let recordedAt = recording.recordedAt {
                            Text(verbatim: RBUI.dateText(recordedAt))
                                .scaledFont(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let category = recording.category, !category.isEmpty {
                            RBBadgeView(text: category, tint: .secondary)
                        }
                    }
                }
                Spacer(minLength: 8)
                if busyId == recording.id {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "plus.circle")
                        .font(.system(size: 20))
                        .foregroundStyle(Color.conduitAccent)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busyId != nil)
        .accessibilityIdentifier("rb.project15.mount.candidate.\(recording.id)")
    }

    private func load() async {
        if isLoading { return }
        isLoading = true
        defer { isLoading = false }
        do {
            recordings = try await RBRecordingLibraryAPI.list(view: "active")
            errorText = nil
            hasLoadedOnce = true
        } catch is CancellationError {
            return
        } catch {
            hasLoadedOnce = true
            errorText = RBProjectErrorText.message(for: error)
        }
    }

    private func mount(_ recording: RBLibraryRecording) {
        guard busyId == nil else { return }
        busyId = recording.id
        mountError = nil
        Task { @MainActor in
            defer { busyId = nil }
            do {
                try await RBProjectAPI.mountRecording(projectId: projectId, recordingId: recording.id)
                onMounted(recording)
            } catch is CancellationError {
            } catch {
                mountError = RBProjectErrorText.message(for: error)
            }
        }
    }
}
