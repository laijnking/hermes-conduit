//
//  RBTaskComposerView.swift
//  Conduit
//
//  屏 05 新建任务：字段 title/goal/deliverable/assigneeType/assignee/due/dueAt/
//  projectId/templateId；模板列表 GET /task-templates；项目列表 GET /brain/projects。
//

import SwiftUI

enum RBTaskComposerStrings {
    static let newTitle = "新建任务"
    static let ideaTitle = "从点子建任务"
    static let close = "关闭"
    static let cancel = "取消"
    static let save = "创建任务"
    static let saving = "正在创建…"
    static let templatesTitle = "从常用事项填入"
    static let templateClear = "不用模板"
    static let sectionFields = "任务内容"
    static let sectionSchedule = "负责人、截止与项目"
    static let titleLabel = "标题"
    static let titlePlaceholder = "这条任务要做什么"
    static let goalLabel = "目标"
    static let goalPlaceholder = "为什么要做、做到什么程度"
    static let deliverableLabel = "交付物"
    static let deliverablePlaceholder = "最后要拿到什么（文件、回复、决定…）"
    static let assigneeLabel = "负责人"
    static let assigneePlaceholder = "负责人名字"
    static let dueLabel = "截止日"
    static let duePlaceholder = "YYYY-MM-DD（可空）"
    static let dueAtToggle = "设置精确时间"
    static let dueAtPicker = "精确时间"
    static let projectLabel = "所属项目"
    static let projectNone = "未挂项目"
    static let personHint = "自己的任务：建好后在详情里点「开始做」，做完填结果。"
    static let hermesHint = "Hermes 的任务：建好后由 Hermes 领取执行，结果会写回收件箱。"
    static let errorPrefix = "创建失败："
    static let titleRequired = "先填一个标题。"
    static let templateUsePrefix = "用过"
    static let templateUseSuffix = "次"
    static let templateFallback = "备用"
}

struct RBTaskComposerView: View {
    let ideaId: String?

    @ObservedObject private var store = RBTasksStore.shared
    @Environment(\.dismiss) private var dismiss

    private let onCreated: (() -> Void)?

    @State private var title: String
    @State private var goal: String
    @State private var deliverable: String
    @State private var assigneeType: RBAssigneeType
    @State private var assignee: String
    @State private var due: String
    @State private var dueAtEnabled: Bool
    @State private var dueAtDate: Date
    @State private var projectId: String
    @State private var templateId: String?
    @State private var selectedTemplateName: String?
    @State private var isSaving = false
    @State private var errorText: String?

    init(
        ideaId: String? = nil,
        template: RBTemplate? = nil,
        onCreated: (() -> Void)? = nil
    ) {
        self.ideaId = ideaId
        self.onCreated = onCreated
        let type = template?.assigneeTypeValue ?? .person
        _title = State(initialValue: template?.title ?? "")
        _goal = State(initialValue: template?.goal ?? "")
        _deliverable = State(initialValue: template?.deliverable ?? "")
        _assigneeType = State(initialValue: type)
        _assignee = State(initialValue: template?.assignee ?? (type == .person ? RBAssigneeType.person.assigneeName : RBAssigneeType.hermes.assigneeName))
        _due = State(initialValue: "")
        _dueAtEnabled = State(initialValue: false)
        _dueAtDate = State(initialValue: Date().addingTimeInterval(3600))
        _projectId = State(initialValue: "")
        _templateId = State(initialValue: template?.id)
        _selectedTemplateName = State(initialValue: template?.templateName)
    }

    private var headerTitle: String {
        ideaId == nil ? RBTaskComposerStrings.newTitle : RBTaskComposerStrings.ideaTitle
    }

    private var canSave: Bool {
        !isSaving && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !store.templates.isEmpty {
                        templatePicker
                    }
                    fieldsCard
                    scheduleCard
                    if let errorText {
                        Text(verbatim: errorText)
                            .scaledFont(.footnote)
                            .foregroundStyle(.orange)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .conduitGlassControl(cornerRadius: 14, interactive: false)
                            .accessibilityIdentifier("rb.screen.05.composer.error")
                    }
                    hintText
                    RBPrimaryButton(
                        title: isSaving ? RBTaskComposerStrings.saving : RBTaskComposerStrings.save,
                        systemImage: "checkmark",
                        isDisabled: !canSave,
                        identifier: "rb.screen.05.composer.save"
                    ) {
                        save()
                    }
                }
                .padding(.horizontal, RBUI.pagePadding)
                .padding(.top, 12)
                .padding(.bottom, 64)
            }
            .scrollDismissesKeyboard(.immediately)
        }
        .navigationTitle(Text(verbatim: headerTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    dismiss()
                } label: {
                    Text(verbatim: RBTaskComposerStrings.close)
                }
                .accessibilityIdentifier("rb.screen.05.composer.close")
            }
        }
        .task {
            await store.loadTemplates()
            await store.loadProjects()
        }
        .onChange(of: assigneeType) { _, newValue in
            let defaults = [
                RBAssigneeType.person.assigneeName,
                RBAssigneeType.hermes.assigneeName,
                RBTaskComposerStrings.assigneeLabel,
            ]
            if assignee.isEmpty || defaults.contains(assignee) {
                assignee = newValue == .person
                    ? RBAssigneeType.person.assigneeName
                    : RBAssigneeType.hermes.assigneeName
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.05.composer")
    }

    // MARK: - 模板

    private var templatePicker: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                RBSectionHeader(
                    title: RBTaskComposerStrings.templatesTitle,
                    trailing: selectedTemplateName
                )
                if templateId != nil {
                    RBQuietButton(
                        title: RBTaskComposerStrings.templateClear,
                        systemImage: "xmark",
                        identifier: "rb.screen.05.composer.templateClear"
                    ) {
                        templateId = nil
                        selectedTemplateName = nil
                    }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.templates) { template in
                        templateChip(template)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private func templateChip(_ template: RBTemplate) -> some View {
        Button {
            apply(template)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: template.templateName)
                    .scaledFont(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(verbatim: templateUseText(template))
                    .scaledFont(.caption2)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 128, alignment: .leading)
            .padding(10)
            .conduitGlassControl(cornerRadius: 14, interactive: false)
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityIdentifier("rb.screen.05.composer.template.\(template.id)")
    }

    private func templateUseText(_ template: RBTemplate) -> String {
        guard let count = template.useCount else { return RBTaskComposerStrings.templateFallback }
        return "\(RBTaskComposerStrings.templateUsePrefix) \(count) \(RBTaskComposerStrings.templateUseSuffix)"
    }

    private func apply(_ template: RBTemplate) {
        if let value = template.title, !value.isEmpty { title = value }
        if let value = template.goal, !value.isEmpty { goal = value }
        if let value = template.deliverable, !value.isEmpty { deliverable = value }
        assigneeType = template.assigneeTypeValue
        let assigned = (template.assignee ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !assigned.isEmpty {
            assignee = assigned
        } else {
            assignee = template.assigneeTypeValue == .person
                ? RBAssigneeType.person.assigneeName
                : RBAssigneeType.hermes.assigneeName
        }
        templateId = template.id
        selectedTemplateName = template.templateName
    }

    // MARK: - 表单

    private var fieldsCard: some View {
        RBCardBox {
            RBSectionHeader(title: RBTaskComposerStrings.sectionFields)
            fieldLabel(RBTaskComposerStrings.titleLabel)
            RBInputField(
                placeholder: RBTaskComposerStrings.titlePlaceholder,
                text: $title,
                axisVertical: true,
                identifier: "rb.screen.05.composer.title"
            )
            fieldLabel(RBTaskComposerStrings.goalLabel)
            RBInputField(
                placeholder: RBTaskComposerStrings.goalPlaceholder,
                text: $goal,
                axisVertical: true,
                identifier: "rb.screen.05.composer.goal"
            )
            fieldLabel(RBTaskComposerStrings.deliverableLabel)
            RBInputField(
                placeholder: RBTaskComposerStrings.deliverablePlaceholder,
                text: $deliverable,
                axisVertical: true,
                identifier: "rb.screen.05.composer.deliverable"
            )
        }
    }

    private var scheduleCard: some View {
        RBCardBox {
            RBSectionHeader(title: RBTaskComposerStrings.sectionSchedule)
            RBSegmentedChoice(
                items: [
                    (RBAssigneeType.person, RBAssigneeType.person.assigneeName),
                    (RBAssigneeType.hermes, RBAssigneeType.hermes.assigneeName),
                ],
                selection: $assigneeType,
                identifier: "rb.screen.05.composer.assigneeType"
            )
            fieldLabel(RBTaskComposerStrings.assigneeLabel)
            RBInputField(
                placeholder: RBTaskComposerStrings.assigneePlaceholder,
                text: $assignee,
                identifier: "rb.screen.05.composer.assignee"
            )
            fieldLabel(RBTaskComposerStrings.dueLabel)
            RBInputField(
                placeholder: RBTaskComposerStrings.duePlaceholder,
                text: $due,
                identifier: "rb.screen.05.composer.due",
                keyboard: .numbersAndPunctuation
            )
            Toggle(isOn: $dueAtEnabled) {
                Text(verbatim: RBTaskComposerStrings.dueAtToggle)
                    .scaledFont(.footnote)
            }
            .accessibilityIdentifier("rb.screen.05.composer.dueAtToggle")
            if dueAtEnabled {
                DatePicker(
                    selection: $dueAtDate,
                    displayedComponents: [.date, .hourAndMinute]
                ) {
                    Text(verbatim: RBTaskComposerStrings.dueAtPicker)
                        .scaledFont(.footnote)
                }
                .accessibilityIdentifier("rb.screen.05.composer.dueAtPicker")
            }
            HStack(spacing: 8) {
                Text(verbatim: RBTaskComposerStrings.projectLabel)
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
                Text(verbatim: RBTaskComposerStrings.projectNone)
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
                Text(verbatim: store.projectName(for: projectId.isEmpty ? nil : projectId) ?? RBTaskComposerStrings.projectNone)
                    .scaledFont(.footnote.weight(.semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .conduitGlassControl(cornerRadius: 17, interactive: false)
        }
        .accessibilityIdentifier("rb.screen.05.composer.project")
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(verbatim: text)
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
    }

    private var hintText: some View {
        Text(verbatim: assigneeType == .person
            ? RBTaskComposerStrings.personHint
            : RBTaskComposerStrings.hermesHint)
            .scaledFont(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }

    // MARK: - 保存

    private func save() {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            errorText = RBTaskComposerStrings.titleRequired
            return
        }
        let trimmedGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDeliverable = deliverable.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedAssignee = assignee.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedDue = due.trimmingCharacters(in: .whitespacesAndNewlines)
        var payload: [String: Any] = [
            "title": trimmedTitle,
            "assigneeType": assigneeType.rawValue,
            "assignee": trimmedAssignee.isEmpty ? assigneeType.assigneeName : trimmedAssignee,
        ]
        if let ideaId, !ideaId.isEmpty { payload["ideaId"] = ideaId }
        if !trimmedGoal.isEmpty { payload["goal"] = trimmedGoal }
        if !trimmedDeliverable.isEmpty { payload["deliverable"] = trimmedDeliverable }
        if !trimmedDue.isEmpty { payload["due"] = trimmedDue }
        if dueAtEnabled { payload["dueAt"] = RBDate.iso(dueAtDate) }
        if !projectId.isEmpty { payload["projectId"] = projectId }
        if let templateId, !templateId.isEmpty { payload["templateId"] = templateId }
        isSaving = true
        errorText = nil
        Task {
            do {
                _ = try await store.create(payload: payload)
                onCreated?()
                dismiss()
            } catch {
                errorText = RBTasksText.errorMessage(error)
                isSaving = false
            }
        }
    }
}
