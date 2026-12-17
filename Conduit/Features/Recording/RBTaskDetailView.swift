//
//  RBTaskDetailView.swift
//  Conduit
//
//  屏 05 详情：展示任务全部字段、状态切换（遵守服务端状态机，409 显示原因）、
//  改期/编辑、归档/删除、批准（写令牌由插件注入）、
//  brief（GET /tasks/{id}/brief）、关联项目（GET /brain/projects）。
//

import SwiftUI

enum RBTaskDetailStrings {
    static let screenTitle = "任务详情"
    static let loadingTitle = "正在读取任务…"
    static let errorTitle = "任务没读出来"
    static let notFoundTitle = "任务不存在"
    static let notFoundHint = "它可能被删除了，或服务端还没同步。下拉重试。"
    static let retry = "重试"
    static let refresh = "刷新"
    static let sectionInfo = "任务信息"
    static let sectionContent = "任务内容"
    static let sectionActions = "推进"
    static let sectionProject = "所属项目"
    static let sectionResult = "结果"
    static let sectionBrief = "任务书"
    static let sectionHistory = "历史"
    static let labelStatus = "状态"
    static let labelDue = "截止"
    static let labelAssignee = "负责人"
    static let labelProject = "项目"
    static let labelSource = "来源"
    static let labelCreated = "创建"
    static let labelUpdated = "更新"
    static let labelCompleted = "完成"
    static let labelClaimed = "领取"
    static let labelArchived = "归档"
    static let labelDeleted = "删除"
    static let labelIdea = "来源点子"
    static let labelTemplate = "模板"
    static let labelPrivacy = "隐私"
    static let labelID = "ID"
    static let labelGoal = "目标"
    static let labelDeliverable = "交付物"
    static let labelDoneCriteria = "完成标准"
    static let labelApproval = "审批"
    static let noGoal = "未填写目标"
    static let noDeliverable = "未填写交付物"
    static let noDoneCriteria = "未填写完成标准"
    static let contentEmpty = "这条任务没有填写目标与交付物。"
    static let resultPlaceholder = "写一句结果，再点「完成」…"
    static let statusMenuTitle = "切换状态"
    static let actionStart = "开始做"
    static let actionComplete = "完成"
    static let actionReopen = "放回待办"
    static let actionCancel = "取消任务"
    static let actionApprove = "批准执行"
    static let actionArchive = "归档"
    static let actionUnarchive = "取消归档"
    static let actionDelete = "移到最近删除"
    static let actionRestore = "恢复"
    static let actionEdit = "编辑"
    static let actionReschedule = "改期"
    static let actionLoadBrief = "查看任务书"
    static let actionReloadBrief = "重新加载任务书"
    static let actionSaveTemplate = "存为常用事项"
    static let templateSaved = "已存为常用事项"
    static let waitingHermes = "等待 Hermes 领取"
    static let doneHint = "这条任务已完成。"
    static let cancelledHint = "这条任务已取消。"
    static let blockedHint = "这条任务被标记为阻塞。放回待办后可以重新开始。"
    static let todoPersonHint = "点「开始做」进入进行中；做完写一句结果，再点「完成」。"
    static let doingPersonHint = "写一句结果，再点「完成」。"
    static let hermesHint = "这条任务交给 Hermes 执行。领取后按任务书跑一次，结果会写回收件箱。"
    static let approvalPendingHint = "这条任务要你批准后才会交给 Hermes 执行。"
    static let approvalApprovedHint = "已批准，Hermes 领取后按任务书执行。"
    static let approvalPendingBadge = "待批准"
    static let approvalTerminalBadge = "未批准（已终结）"
    static let approvalApprovedPrefix = "已批准"
    static let approvalPendingState = "待批准"
    static let approvalApprovedState = "已批准"
    static let approvalByPrefix = "批准人："
    static let approvalTokenHint = "写令牌由 Hermes 插件自动注入，无需手动填写。"
    static let rescheduleToday = "今天"
    static let rescheduleTomorrow = "明天"
    static let rescheduleThreeDays = "三天后"
    static let rescheduleWeek = "一周后"
    static let rescheduleClear = "清除截止"
    static let deleteConfirmTitle = "删除任务？"
    static let deleteConfirmMessage = "删除后可在最近删除里恢复；进行中任务要先取消任务，再归档或删除。"
    static let deleteConfirmAction = "移到最近删除"
    static let cancelConfirmTitle = "取消任务？"
    static let cancelConfirmMessage = "取消是终态，不会回到待办；要继续做请新建任务。"
    static let cancelConfirmAction = "取消任务"
    static let dialogCancel = "取消"
    static let briefEmpty = "任务书为空。"
    static let briefLoading = "正在加载任务书…"
    static let briefErrorPrefix = "任务书没取到："
    static let historyEmpty = "还没有历史记录。"
    static let resultRequired = "写一句结果，再点完成。"
    static let titleRequired = "标题不能为空。"
    static let editTitle = "编辑任务"
    static let editTitleField = "标题"
    static let editGoalField = "目标"
    static let editDeliverableField = "交付物"
    static let editAssigneeField = "负责人"
    static let editDueField = "截止日 YYYY-MM-DD"
    static let editDueAtToggle = "设置精确时间"
    static let editDueAtPicker = "精确时间"
    static let editSave = "保存"
    static let editCancel = "取消"
    static let editProjectNone = "未挂项目"
    static let editProjectChooser = "选择项目"
    static let projectChoose = "选择项目"
    static let projectNone = "未挂项目"
    static let projectEmpty = "还没有可选项目"
    static let projectPickerLabel = "选择所属项目"
    static let actionErrorTitle = "操作失败"
    static let historyCountSuffix = "条"
    static let valueNotSet = "—"
    static let more = "更多"
}

struct RBTaskDetailView: View {
    let taskId: String

    @ObservedObject private var store = RBTasksStore.shared

    @State private var loadedTask: RBTask?
    @State private var isLoading = false
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var isBusy = false
    @State private var resultInput = ""
    @State private var brief: String?
    @State private var briefError: String?
    @State private var briefLoading = false
    @State private var briefLoaded = false
    @State private var templateSaved = false
    @State private var pendingDelete = false
    @State private var pendingCancel = false
    @State private var showEdit = false

    private var task: RBTask? {
        store.task(id: taskId) ?? loadedTask
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if isLoading && task == nil && loadError == nil {
                        RBStateView(
                            kind: .loading,
                            title: RBTaskDetailStrings.loadingTitle,
                            identifier: "rb.screen.05.detail.loading"
                        )
                    } else if let loadError, task == nil {
                        RBStateView(
                            kind: .error,
                            title: RBTaskDetailStrings.errorTitle,
                            message: loadError,
                            actionTitle: RBTaskDetailStrings.retry,
                            action: { Task { await load() } },
                            identifier: "rb.screen.05.detail.error"
                        )
                    } else if let task {
                        headerCard(task)
                        if let actionError {
                            actionErrorCard(actionError)
                        }
                        actionsCard(task)
                        contentCard(task)
                        infoCard(task)
                        projectCard(task)
                        if let result = task.resultText {
                            resultCard(result)
                        }
                        briefCard
                        historyCard(task)
                    } else {
                        RBStateView(
                            kind: .empty,
                            title: RBTaskDetailStrings.notFoundTitle,
                            message: RBTaskDetailStrings.notFoundHint,
                            actionTitle: RBTaskDetailStrings.retry,
                            action: { Task { await load() } },
                            identifier: "rb.screen.05.detail.missing"
                        )
                    }
                }
                .padding(.horizontal, RBUI.pagePadding)
                .padding(.top, 12)
                .padding(.bottom, 80)
            }
            .scrollDismissesKeyboard(.immediately)
            .refreshable {
                await load()
            }
        }
        .navigationTitle(Text(verbatim: RBTaskDetailStrings.screenTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    Task { await load() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .accessibilityLabel(Text(verbatim: RBTaskDetailStrings.refresh))
                .accessibilityIdentifier("rb.screen.05.detail.refresh")
            }
        }
        .task {
            await load()
            await store.loadProjects()
            await loadBrief(force: false)
        }
        .confirmationDialog(
            RBTaskDetailStrings.deleteConfirmTitle,
            isPresented: $pendingDelete
        ) {
            Button(role: .destructive) {
                if let task {
                    mutate { _ = try await store.setDeleted(id: task.id, true) }
                }
            } label: {
                Text(verbatim: RBTaskDetailStrings.deleteConfirmAction)
            }
            Button(role: .cancel) {} label: {
                Text(verbatim: RBTaskDetailStrings.dialogCancel)
            }
        } message: {
            Text(verbatim: RBTaskDetailStrings.deleteConfirmMessage)
        }
        .confirmationDialog(
            RBTaskDetailStrings.cancelConfirmTitle,
            isPresented: $pendingCancel
        ) {
            Button(role: .destructive) {
                if let task {
                    cancel(task)
                }
            } label: {
                Text(verbatim: RBTaskDetailStrings.cancelConfirmAction)
            }
            Button(role: .cancel) {} label: {
                Text(verbatim: RBTaskDetailStrings.dialogCancel)
            }
        } message: {
            Text(verbatim: RBTaskDetailStrings.cancelConfirmMessage)
        }
        .sheet(isPresented: $showEdit) {
            if let task {
                RBTaskEditSheet(task: task)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.05.detail")
    }

    // MARK: - 卡片

    private func headerCard(_ task: RBTask) -> some View {
        RBCardBox {
            HStack(spacing: 6) {
                RBBadgeView(text: task.statusValue.statusName, tint: statusTint(task.statusValue))
                if task.isAwaitingApproval {
                    RBBadgeView(text: RBTaskDetailStrings.approvalPendingBadge, tint: .orange)
                        .accessibilityIdentifier("rb.screen.05.detail.approvalBadge")
                }
                if let privacy = task.privacyText {
                    RBBadgeView(text: privacy, tint: .secondary)
                }
                Spacer(minLength: 0)
            }
            Text(verbatim: task.taskTitle)
                .scaledFont(.title3.weight(.semibold))
                .textSelection(.enabled)
                .accessibilityIdentifier("rb.screen.05.detail.title")
        }
    }

    private func statusTint(_ status: RBTaskStatus) -> Color {
        switch status {
        case .todo: return .secondary
        case .doing: return Color.conduitAccent
        case .blocked: return .orange
        case .done: return .green
        case .cancelled: return .secondary
        }
    }

    private func actionErrorCard(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(verbatim: message)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("rb.screen.05.detail.actionError")
    }

    private func actionsCard(_ task: RBTask) -> some View {
        RBCardBox {
            RBSectionHeader(title: RBTaskDetailStrings.sectionActions)
            hintText(task)
            if task.assigneeTypeValue == .person && task.statusValue == .doing && !task.isDeleted {
                RBInputField(
                    placeholder: RBTaskDetailStrings.resultPlaceholder,
                    text: $resultInput,
                    axisVertical: true,
                    identifier: "rb.screen.05.detail.resultInput"
                )
            }
            if task.assigneeTypeValue == .hermes || task.approval != nil {
                approvalSection(task)
            }
            primaryActions(task)
            secondaryActions(task)
        }
    }

    @ViewBuilder
    private func hintText(_ task: RBTask) -> some View {
        if task.isDeleted {
            Text(verbatim: RBTaskDetailStrings.actionRestore)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
        } else if task.statusValue == .done {
            Text(verbatim: RBTaskDetailStrings.doneHint)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
        } else if task.statusValue == .cancelled {
            Text(verbatim: RBTaskDetailStrings.cancelledHint)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
        } else if task.isArchived {
            Text(verbatim: RBTaskDetailStrings.actionUnarchive)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
        } else if task.assigneeTypeValue == .hermes {
            Text(verbatim: RBTaskDetailStrings.hermesHint)
                .scaledFont(.footnote)
                .foregroundStyle(.secondary)
        } else {
            switch task.statusValue {
            case .todo:
                Text(verbatim: RBTaskDetailStrings.todoPersonHint)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            case .doing:
                Text(verbatim: RBTaskDetailStrings.doingPersonHint)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            case .blocked:
                Text(verbatim: RBTaskDetailStrings.blockedHint)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            case .done, .cancelled:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private func approvalSection(_ task: RBTask) -> some View {
        if let approval = task.approval {
            if approval.isApproved {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: task.approvalDetailText ?? RBTaskDetailStrings.approvalApprovedState)
                        .scaledFont(.footnote.weight(.semibold))
                        .foregroundStyle(.green)
                        .accessibilityIdentifier("rb.screen.05.detail.approvalState")
                    Text(verbatim: RBTaskDetailStrings.approvalApprovedHint)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                }
            } else if approval.required && task.isOpen {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: RBTaskDetailStrings.approvalPendingHint)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("rb.screen.05.detail.approvalState")
                    Text(verbatim: RBTaskDetailStrings.approvalTokenHint)
                        .scaledFont(.caption2)
                        .foregroundStyle(.secondary)
                    RBPrimaryButton(
                        title: RBTaskDetailStrings.actionApprove,
                        systemImage: "checkmark.seal",
                        isDisabled: isBusy || task.isArchived || task.isDeleted,
                        identifier: "rb.screen.05.detail.approve"
                    ) {
                        approve(task)
                    }
                }
            } else if approval.required {
                Text(verbatim: RBTaskDetailStrings.approvalTerminalBadge)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func primaryActions(_ task: RBTask) -> some View {
        if task.isDeleted {
            RBPrimaryButton(
                title: RBTaskDetailStrings.actionRestore,
                systemImage: "arrow.uturn.backward",
                isDisabled: isBusy,
                identifier: "rb.screen.05.detail.restore"
            ) {
                restore(task)
            }
        } else if task.assigneeTypeValue == .person && task.statusValue == .todo && !task.isArchived {
            RBPrimaryButton(
                title: RBTaskDetailStrings.actionStart,
                systemImage: "play.fill",
                isDisabled: isBusy,
                identifier: "rb.screen.05.detail.start"
            ) {
                updateStatus(.doing, task: task)
            }
        } else if task.assigneeTypeValue == .person && task.statusValue == .doing {
            RBPrimaryButton(
                title: RBTaskDetailStrings.actionComplete,
                systemImage: "checkmark",
                isDisabled: isBusy || resultInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                identifier: "rb.screen.05.detail.complete"
            ) {
                updateStatus(.done, task: task)
            }
        } else if task.assigneeTypeValue == .person && task.statusValue == .blocked {
            RBPrimaryButton(
                title: RBTaskDetailStrings.actionReopen,
                systemImage: "arrow.uturn.backward",
                isDisabled: isBusy,
                identifier: "rb.screen.05.detail.reopen"
            ) {
                updateStatus(.todo, task: task)
            }
        } else if task.assigneeTypeValue == .hermes && task.isOpen {
            if task.isAwaitingApproval {
                Text(verbatim: RBTaskDetailStrings.approvalPendingState)
                    .scaledFont(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text(verbatim: RBTaskDetailStrings.waitingHermes)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func secondaryActions(_ task: RBTask) -> some View {
        statusMenu(task)
        HStack(spacing: 8) {
            rescheduleMenu(task)
            RBQuietButton(
                title: RBTaskDetailStrings.actionEdit,
                systemImage: "pencil",
                isDisabled: isBusy || task.isDeleted,
                identifier: "rb.screen.05.detail.edit"
            ) {
                showEdit = true
            }
            Spacer(minLength: 0)
        }
        HStack(spacing: 8) {
            RBQuietButton(
                title: RBTaskDetailStrings.actionSaveTemplate,
                systemImage: "square.on.square",
                isDisabled: isBusy,
                identifier: "rb.screen.05.detail.saveTemplate"
            ) {
                saveTemplate(task)
            }
            if templateSaved {
                Text(verbatim: RBTaskDetailStrings.templateSaved)
                    .scaledFont(.caption)
                    .foregroundStyle(.green)
            }
            Spacer(minLength: 0)
        }
        HStack(spacing: 8) {
            if task.isDeleted {
                RBQuietButton(
                    title: RBTaskDetailStrings.actionRestore,
                    systemImage: "arrow.uturn.backward",
                    isDisabled: isBusy,
                    identifier: "rb.screen.05.detail.restoreBottom"
                ) {
                    restore(task)
                }
            } else if task.statusValue == .doing {
                RBQuietButton(
                    title: RBTaskDetailStrings.actionCancel,
                    systemImage: "xmark",
                    tint: .orange,
                    isDisabled: isBusy,
                    identifier: "rb.screen.05.detail.cancel"
                ) {
                    pendingCancel = true
                }
            } else {
                if !task.isArchived {
                    RBQuietButton(
                        title: RBTaskDetailStrings.actionArchive,
                        systemImage: "archivebox",
                        isDisabled: isBusy,
                        identifier: "rb.screen.05.detail.archive"
                    ) {
                        archive(task, archived: true)
                    }
                } else {
                    RBQuietButton(
                        title: RBTaskDetailStrings.actionUnarchive,
                        systemImage: "archivebox.fill",
                        isDisabled: isBusy,
                        identifier: "rb.screen.05.detail.unarchive"
                    ) {
                        archive(task, archived: false)
                    }
                }
                RBQuietButton(
                    title: RBTaskDetailStrings.actionDelete,
                    systemImage: "trash",
                    tint: .orange,
                    isDisabled: isBusy,
                    identifier: "rb.screen.05.detail.delete"
                ) {
                    pendingDelete = true
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func statusMenu(_ task: RBTask) -> some View {
        Menu {
            ForEach(RBTaskStatus.allCases, id: \.self) { status in
                Button {
                    updateStatus(status, task: task)
                } label: {
                    Text(verbatim: status.statusName)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.left.arrow.right")
                    .font(.system(size: 13, weight: .semibold))
                Text(verbatim: RBTaskDetailStrings.statusMenuTitle)
                    .scaledFont(.footnote.weight(.semibold))
            }
            .foregroundStyle(Color.conduitAccent)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .conduitGlassControl(cornerRadius: 17, tint: Color.conduitAccent.opacity(0.10))
        }
        .disabled(isBusy || task.isDeleted)
        .accessibilityIdentifier("rb.screen.05.detail.statusMenu")
    }

    private func rescheduleMenu(_ task: RBTask) -> some View {
        Menu {
            Button {
                reschedule(task, days: 0)
            } label: {
                Text(verbatim: RBTaskDetailStrings.rescheduleToday)
            }
            Button {
                reschedule(task, days: 1)
            } label: {
                Text(verbatim: RBTaskDetailStrings.rescheduleTomorrow)
            }
            Button {
                reschedule(task, days: 3)
            } label: {
                Text(verbatim: RBTaskDetailStrings.rescheduleThreeDays)
            }
            Button {
                reschedule(task, days: 7)
            } label: {
                Text(verbatim: RBTaskDetailStrings.rescheduleWeek)
            }
            Divider()
            Button {
                reschedule(task, days: nil)
            } label: {
                Text(verbatim: RBTaskDetailStrings.rescheduleClear)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "calendar")
                    .font(.system(size: 13, weight: .semibold))
                Text(verbatim: RBTaskDetailStrings.actionReschedule)
                    .scaledFont(.footnote.weight(.semibold))
            }
            .foregroundStyle(Color.conduitAccent)
            .padding(.horizontal, 12)
            .frame(minHeight: 34)
            .conduitGlassControl(cornerRadius: 17, tint: Color.conduitAccent.opacity(0.10))
        }
        .disabled(isBusy || task.isDeleted)
        .accessibilityIdentifier("rb.screen.05.detail.reschedule")
    }

    private func contentCard(_ task: RBTask) -> some View {
        RBCardBox {
            RBSectionHeader(title: RBTaskDetailStrings.sectionContent)
            let goal = trimmed(task.goal)
            let deliverable = trimmed(task.deliverable)
            let criteria = trimmed(task.doneCriteria)
            if goal.isEmpty && deliverable.isEmpty && criteria.isEmpty {
                Text(verbatim: RBTaskDetailStrings.contentEmpty)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                if !goal.isEmpty {
                    labelBlock(RBTaskDetailStrings.labelGoal, goal, identifier: "rb.screen.05.detail.goal")
                }
                if !deliverable.isEmpty {
                    labelBlock(
                        RBTaskDetailStrings.labelDeliverable,
                        deliverable,
                        identifier: "rb.screen.05.detail.deliverable"
                    )
                }
                if !criteria.isEmpty {
                    labelBlock(
                        RBTaskDetailStrings.labelDoneCriteria,
                        criteria,
                        identifier: "rb.screen.05.detail.doneCriteria"
                    )
                }
            }
        }
    }

    private func labelBlock(_ label: String, _ value: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: label)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
            Text(verbatim: value)
                .scaledFont(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .accessibilityIdentifier(identifier)
        }
    }

    private func infoCard(_ task: RBTask) -> some View {
        RBCardBox {
            RBSectionHeader(title: RBTaskDetailStrings.sectionInfo)
            RBInfoRow(label: RBTaskDetailStrings.labelStatus, value: task.statusValue.statusName)
            RBInfoRow(label: RBTaskDetailStrings.labelDue, value: task.dueText ?? RBTaskDetailStrings.valueNotSet)
            RBInfoRow(label: RBTaskDetailStrings.labelAssignee, value: task.assigneeLabel)
            if task.approval != nil {
                RBInfoRow(
                    label: RBTaskDetailStrings.labelApproval,
                    value: task.approvalText ?? RBTaskDetailStrings.valueNotSet
                )
            }
            if let privacy = task.privacyText {
                RBInfoRow(label: RBTaskDetailStrings.labelPrivacy, value: privacy)
            }
            RBInfoRow(label: RBTaskDetailStrings.labelSource, value: task.sourceLabel)
            if let projectName = store.projectName(for: task.projectId) {
                RBInfoRow(label: RBTaskDetailStrings.labelProject, value: projectName)
            } else {
                RBInfoRow(label: RBTaskDetailStrings.labelProject, value: RBTaskDetailStrings.projectNone)
            }
            if let value = nonEmpty(task.claimedBy) {
                RBInfoRow(label: RBTaskDetailStrings.labelClaimed, value: value)
            }
            if let value = nonEmpty(task.claimedAt) {
                RBInfoRow(label: RBTaskDetailStrings.labelClaimed, value: RBInboxTime.absolute(value))
            }
            if let value = nonEmpty(task.createdAt) {
                RBInfoRow(label: RBTaskDetailStrings.labelCreated, value: RBInboxTime.absolute(value))
            }
            if let value = nonEmpty(task.updatedAt) {
                RBInfoRow(label: RBTaskDetailStrings.labelUpdated, value: RBInboxTime.absolute(value))
            }
            if let value = nonEmpty(task.completedAt) {
                RBInfoRow(label: RBTaskDetailStrings.labelCompleted, value: RBInboxTime.absolute(value))
            }
            if let value = nonEmpty(task.archivedAt) {
                RBInfoRow(label: RBTaskDetailStrings.labelArchived, value: RBInboxTime.absolute(value))
            }
            if let value = nonEmpty(task.deletedAt) {
                RBInfoRow(label: RBTaskDetailStrings.labelDeleted, value: RBInboxTime.absolute(value))
            }
            if let value = nonEmpty(task.ideaId) {
                RBInfoRow(label: RBTaskDetailStrings.labelIdea, value: value)
            }
            if let value = nonEmpty(task.templateId) {
                RBInfoRow(label: RBTaskDetailStrings.labelTemplate, value: value)
            }
            RBInfoRow(label: RBTaskDetailStrings.labelID, value: task.id)
        }
    }

    private func projectCard(_ task: RBTask) -> some View {
        RBCardBox {
            HStack(alignment: .center, spacing: 8) {
                Text(verbatim: RBTaskDetailStrings.sectionProject)
                    .scaledFont(.subheadline.weight(.semibold))
                Spacer(minLength: 8)
                Menu {
                    Button {
                        assignProject(task, projectId: nil)
                    } label: {
                        Text(verbatim: RBTaskDetailStrings.projectNone)
                    }
                    ForEach(store.projects) { project in
                        Button {
                            assignProject(task, projectId: project.id)
                        } label: {
                            Text(verbatim: project.projectName)
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(verbatim: store.projectName(for: task.projectId) ?? RBTaskDetailStrings.projectNone)
                            .scaledFont(.footnote.weight(.semibold))
                            .foregroundStyle(task.projectId == nil ? Color.secondary : Color.primary)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: 34)
                    .conduitGlassControl(cornerRadius: 17, interactive: false)
                }
                .disabled(isBusy || task.isDeleted)
                .accessibilityLabel(Text(verbatim: RBTaskDetailStrings.projectPickerLabel))
                .accessibilityIdentifier("rb.screen.05.detail.projectPicker")
            }
            if store.projects.isEmpty {
                Text(verbatim: RBTaskDetailStrings.projectEmpty)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func resultCard(_ result: String) -> some View {
        RBCardBox {
            RBSectionHeader(title: RBTaskDetailStrings.sectionResult)
            Text(verbatim: result)
                .scaledFont(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
                .accessibilityIdentifier("rb.screen.05.detail.result")
        }
    }

    private var briefCard: some View {
        RBCardBox {
            HStack(alignment: .center, spacing: 8) {
                RBSectionHeader(title: RBTaskDetailStrings.sectionBrief)
                Spacer(minLength: 8)
                RBQuietButton(
                    title: briefLoaded
                        ? RBTaskDetailStrings.actionReloadBrief
                        : RBTaskDetailStrings.actionLoadBrief,
                    systemImage: "doc.text",
                    isDisabled: briefLoading,
                    identifier: "rb.screen.05.detail.loadBrief"
                ) {
                    Task { await loadBrief(force: true) }
                }
            }
            if briefLoading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(verbatim: RBTaskDetailStrings.briefLoading)
                        .scaledFont(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if let briefError {
                Text(verbatim: RBTaskDetailStrings.briefErrorPrefix + briefError)
                    .scaledFont(.footnote)
                    .foregroundStyle(.orange)
                    .accessibilityIdentifier("rb.screen.05.detail.briefError")
            } else if let brief, !brief.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(verbatim: brief)
                    .scaledFont(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("rb.screen.05.detail.brief")
            } else if briefLoaded {
                Text(verbatim: RBTaskDetailStrings.briefEmpty)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("rb.screen.05.detail.brief")
            }
        }
    }

    private func historyCard(_ task: RBTask) -> some View {
        let entries = task.historyEntries
        return RBCardBox {
            RBSectionHeader(
                title: RBTaskDetailStrings.sectionHistory,
                trailing: "\(entries.count) \(RBTaskDetailStrings.historyCountSuffix)"
            )
            if entries.isEmpty {
                Text(verbatim: RBTaskDetailStrings.historyEmpty)
                    .scaledFont(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    historyRow(entry)
                }
            }
        }
    }

    private func historyRow(_ entry: RBTaskHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(verbatim: entry.actionText)
                    .scaledFont(.footnote.weight(.semibold))
                if let by = entry.by, !by.isEmpty {
                    Text(verbatim: by)
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                if let at = entry.at, !at.isEmpty {
                    Text(verbatim: RBInboxTime.absolute(at))
                        .scaledFont(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            if let note = entry.note, !note.isEmpty {
                Text(verbatim: note)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        let text = (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private func trimmed(_ value: String?) -> String {
        (value ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 数据与动作

    private func load() async {
        if loadedTask == nil && task == nil {
            isLoading = true
        }
        do {
            let fetched = try await RBTasksAPI.detail(id: taskId)
            loadedTask = fetched
            store.replace(fetched)
            loadError = nil
            isLoading = false
            if resultInput.isEmpty, let result = fetched.resultText {
                resultInput = result
            }
        } catch is CancellationError {
            isLoading = false
        } catch {
            loadError = RBTasksText.errorMessage(error)
            isLoading = false
        }
    }

    private func loadBrief(force: Bool) async {
        if briefLoading { return }
        if briefLoaded && !force && brief != nil { return }
        briefLoading = true
        do {
            let text = try await store.brief(id: taskId)
            brief = text
            briefError = nil
            briefLoaded = true
        } catch {
            briefError = RBTasksText.errorMessage(error)
            briefLoaded = true
        }
        briefLoading = false
    }

    private func mutate(_ operation: @escaping () async throws -> Void) {
        guard !isBusy else { return }
        isBusy = true
        actionError = nil
        Task {
            do {
                try await operation()
            } catch {
                actionError = RBTasksText.errorMessage(error)
            }
            isBusy = false
        }
    }

    private func updateStatus(_ status: RBTaskStatus, task: RBTask) {
        guard !isBusy else { return }
        var payload: [String: Any] = ["status": status.rawValue]
        if status == .done && task.assigneeTypeValue == .person {
            let text = resultInput.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                actionError = RBTaskDetailStrings.resultRequired
                return
            }
            payload["result"] = text
        }
        mutate {
            _ = try await store.patch(id: task.id, payload: payload)
            if status == .done {
                resultInput = ""
            }
        }
    }

    private func cancel(_ task: RBTask) {
        updateStatus(.cancelled, task: task)
    }

    private func approve(_ task: RBTask) {
        mutate {
            _ = try await store.approve(id: task.id)
        }
    }

    private func archive(_ task: RBTask, archived: Bool) {
        mutate {
            _ = try await store.setArchived(id: task.id, archived)
        }
    }

    private func restore(_ task: RBTask) {
        mutate {
            _ = try await store.setDeleted(id: task.id, false)
        }
    }

    private func reschedule(_ task: RBTask, days: Int?) {
        var payload: [String: Any] = ["dueAt": ""]
        if let days {
            let date = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
            payload["due"] = RBDate.dayKey(date)
        } else {
            payload["due"] = ""
        }
        mutate {
            _ = try await store.patch(id: task.id, payload: payload)
        }
    }

    private func assignProject(_ task: RBTask, projectId: String?) {
        mutate {
            _ = try await store.patch(id: task.id, payload: ["projectId": projectId ?? ""])
        }
    }

    private func saveTemplate(_ task: RBTask) {
        mutate {
            _ = try await store.saveTemplate(taskId: task.id)
            templateSaved = true
        }
    }
}

// MARK: - 编辑任务

private struct RBTaskEditSheet: View {
    let task: RBTask

    @ObservedObject private var store = RBTasksStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var goal: String
    @State private var deliverable: String
    @State private var assigneeType: RBAssigneeType
    @State private var assignee: String
    @State private var due: String
    @State private var dueAtEnabled: Bool
    @State private var dueAtDate: Date
    @State private var projectId: String
    @State private var isSaving = false
    @State private var errorText: String?

    init(task: RBTask) {
        self.task = task
        _title = State(initialValue: task.title ?? "")
        _goal = State(initialValue: task.goal ?? "")
        _deliverable = State(initialValue: task.deliverable ?? "")
        _assigneeType = State(initialValue: task.assigneeTypeValue)
        _assignee = State(initialValue: task.assignee ?? task.assigneeTypeValue.assigneeName)
        _due = State(initialValue: task.due ?? "")
        let parsed = task.dueAtDate
        _dueAtEnabled = State(initialValue: parsed != nil)
        _dueAtDate = State(initialValue: parsed ?? Date().addingTimeInterval(3600))
        _projectId = State(initialValue: task.projectId ?? "")
    }

    var body: some View {
        NavigationStack {
            ZStack {
                RBScreenBackdrop()
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        fieldsCard
                        if let errorText {
                            Text(verbatim: errorText)
                                .scaledFont(.footnote)
                                .foregroundStyle(.orange)
                                .accessibilityIdentifier("rb.screen.05.detail.edit.error")
                        }
                        RBPrimaryButton(
                            title: RBTaskDetailStrings.editSave,
                            systemImage: "checkmark",
                            isDisabled: isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                            identifier: "rb.screen.05.detail.edit.save"
                        ) {
                            save()
                        }
                    }
                    .padding(.horizontal, RBUI.pagePadding)
                    .padding(.top, 12)
                    .padding(.bottom, 56)
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle(Text(verbatim: RBTaskDetailStrings.editTitle))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        dismiss()
                    } label: {
                        Text(verbatim: RBTaskDetailStrings.editCancel)
                    }
                    .accessibilityIdentifier("rb.screen.05.detail.edit.cancel")
                }
            }
            .task {
                await store.loadProjects()
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("rb.screen.05.detail.edit")
        }
    }

    private var fieldsCard: some View {
        RBCardBox {
            Text(verbatim: RBTaskDetailStrings.editTitleField)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
            RBInputField(
                placeholder: RBTaskDetailStrings.editTitleField,
                text: $title,
                axisVertical: true,
                identifier: "rb.screen.05.detail.edit.title"
            )
            Text(verbatim: RBTaskDetailStrings.editGoalField)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
            RBInputField(
                placeholder: RBTaskDetailStrings.editGoalField,
                text: $goal,
                axisVertical: true,
                identifier: "rb.screen.05.detail.edit.goal"
            )
            Text(verbatim: RBTaskDetailStrings.editDeliverableField)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
            RBInputField(
                placeholder: RBTaskDetailStrings.editDeliverableField,
                text: $deliverable,
                axisVertical: true,
                identifier: "rb.screen.05.detail.edit.deliverable"
            )
            RBSegmentedChoice(
                items: [
                    (RBAssigneeType.person, RBAssigneeType.person.assigneeName),
                    (RBAssigneeType.hermes, RBAssigneeType.hermes.assigneeName),
                ],
                selection: $assigneeType,
                identifier: "rb.screen.05.detail.edit.assigneeType"
            )
            Text(verbatim: RBTaskDetailStrings.editAssigneeField)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
            RBInputField(
                placeholder: RBTaskDetailStrings.editAssigneeField,
                text: $assignee,
                identifier: "rb.screen.05.detail.edit.assignee"
            )
            Text(verbatim: RBTaskDetailStrings.editDueField)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
            RBInputField(
                placeholder: RBTaskDetailStrings.editDueField,
                text: $due,
                identifier: "rb.screen.05.detail.edit.due",
                keyboard: .numbersAndPunctuation
            )
            Toggle(isOn: $dueAtEnabled) {
                Text(verbatim: RBTaskDetailStrings.editDueAtToggle)
                    .scaledFont(.footnote)
            }
            .accessibilityIdentifier("rb.screen.05.detail.edit.dueAtToggle")
            if dueAtEnabled {
                DatePicker(
                    selection: $dueAtDate,
                    displayedComponents: [.date, .hourAndMinute]
                ) {
                    Text(verbatim: RBTaskDetailStrings.editDueAtPicker)
                        .scaledFont(.footnote)
                }
                .accessibilityIdentifier("rb.screen.05.detail.edit.dueAtPicker")
            }
            HStack(spacing: 8) {
                Text(verbatim: RBTaskDetailStrings.labelProject)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                projectMenu
            }
        }
    }

    private var projectMenu: some View {
        Menu {
            Button {
                projectId = ""
            } label: {
                Text(verbatim: RBTaskDetailStrings.editProjectNone)
            }
            ForEach(store.projects) { project in
                Button {
                    projectId = project.id
                } label: {
                    Text(verbatim: project.projectName)
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(verbatim: store.projectName(for: projectId.isEmpty ? nil : projectId) ?? RBTaskDetailStrings.editProjectNone)
                    .scaledFont(.footnote.weight(.semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .conduitGlassControl(cornerRadius: 17, interactive: false)
        }
        .accessibilityIdentifier("rb.screen.05.detail.edit.project")
    }

    private func save() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorText = RBTaskDetailStrings.titleRequired
            return
        }
        let trimmedAssignee = assignee.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = [
            "title": trimmedTitle,
            "goal": goal.trimmingCharacters(in: .whitespacesAndNewlines),
            "deliverable": deliverable.trimmingCharacters(in: .whitespacesAndNewlines),
            "assigneeType": assigneeType.rawValue,
            "assignee": trimmedAssignee.isEmpty ? assigneeType.assigneeName : trimmedAssignee,
            "due": due.trimmingCharacters(in: .whitespacesAndNewlines),
            "projectId": projectId,
        ]
        payload["dueAt"] = dueAtEnabled ? RBDate.iso(dueAtDate) : ""
        isSaving = true
        errorText = nil
        Task {
            do {
                _ = try await store.patch(id: task.id, payload: payload)
                dismiss()
            } catch {
                errorText = RBTasksText.errorMessage(error)
                isSaving = false
            }
        }
    }
}
