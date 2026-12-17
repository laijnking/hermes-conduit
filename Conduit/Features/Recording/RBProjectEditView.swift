//
//  RBProjectEditView.swift
//  Conduit
//
//  屏 25「新建 / 编辑项目」：名称与分类必填，goal/nextAction/status 可编辑。
//  新建 POST brain/projects；编辑 PATCH brain/projects/{id} 存字段，
//  改名单独走 PATCH projects/{id} {"name"}。删除/归档入口统一进屏 26。
//

import SwiftUI

struct RBProjectEditView: View {
    private let project: RBProjectSummary?
    private let onCancel: (() -> Void)?
    private let onSaved: ((String) -> Void)?
    private let onRequestDelete: ((RBProjectSummary) -> Void)?

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var category: String
    @State private var goal: String
    @State private var nextAction: String
    @State private var status: String
    @State private var saving = false
    @State private var errorText: String?
    @State private var localDeleteTarget: RBProjectSummary?

    private static let statusItems: [(value: String, title: String)] = [
        ("active", "进行中"),
        ("paused", "搁置"),
        ("closed", "收尾")
    ]

    init(
        project: RBProjectSummary? = nil,
        onCancel: (() -> Void)? = nil,
        onSaved: ((String) -> Void)? = nil,
        onRequestDelete: ((RBProjectSummary) -> Void)? = nil
    ) {
        self.project = project
        self.onCancel = onCancel
        self.onSaved = onSaved
        self.onRequestDelete = onRequestDelete
        _name = State(initialValue: project?.name ?? "")
        _category = State(initialValue: project?.category ?? "")
        _goal = State(initialValue: project?.goal ?? "")
        _nextAction = State(initialValue: project?.nextAction ?? "")
        _status = State(initialValue: project?.status ?? "active")
    }

    private var isEditing: Bool { project != nil }

    private var canSave: Bool {
        !rbProjectTrimmed(name).isEmpty && !rbProjectTrimmed(category).isEmpty && !saving
    }

    private var missingRequired: Bool {
        rbProjectTrimmed(name).isEmpty || rbProjectTrimmed(category).isEmpty
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(spacing: 0) {
                header
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let errorText {
                            RBErrorBanner(message: errorText, identifier: "rb.project25.error")
                        }
                        fieldsCard
                        if let project {
                            manageCard(project)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 12)
                    .padding(.bottom, 24)
                }
                .scrollDismissesKeyboard(.immediately)
                saveBar
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.25")
        .interactiveDismissDisabled(saving)
        .sheet(item: $localDeleteTarget) { target in
            RBProjectDeleteSheet(
                project: target,
                onCancel: { localDeleteTarget = nil },
                onDeleted: { _ in
                    localDeleteTarget = nil
                    close()
                },
                onArchived: { archivedName in
                    localDeleteTarget = nil
                    if let onSaved {
                        onSaved(archivedName)
                    } else {
                        close()
                    }
                }
            )
        }
    }

    // MARK: - 头部/表单

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: isEditing ? "编辑项目" : "新建项目")
                    .scaledFont(.headline)
                Text(verbatim: isEditing
                     ? "改名只改项目容器；录音里的原话与待办都不动。"
                     : "名称和分类必填，其余可以留空。")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button {
                close()
            } label: {
                Text(verbatim: "关闭")
                    .scaledFont(.footnote.weight(.semibold))
                    .padding(.horizontal, 10)
                    .frame(minHeight: 32)
            }
            .buttonStyle(PressableButtonStyle())
            .conduitGlassControl(cornerRadius: 16)
            .disabled(saving)
            .accessibilityIdentifier("rb.project25.close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var fieldsCard: some View {
        RBCardBox(padding: 14) {
            VStack(alignment: .leading, spacing: 12) {
                fieldLabel("名称（必填）")
                RBInputField(
                    placeholder: "比如：装修、客户回款、家庭教育",
                    text: $name,
                    identifier: "rb.project25.name"
                )
                fieldLabel("分类（必填）")
                RBInputField(
                    placeholder: "比如：工作、家庭、其他",
                    text: $category,
                    identifier: "rb.project25.category"
                )
                fieldLabel("一句话目标")
                RBInputField(
                    placeholder: "这个项目要达成什么（最多 120 字）",
                    text: $goal,
                    axisVertical: true,
                    identifier: "rb.project25.goal"
                )
                fieldLabel("下一步")
                RBInputField(
                    placeholder: "下次打开时最该做的那件事（最多 30 字）",
                    text: $nextAction,
                    identifier: "rb.project25.nextAction"
                )
                Divider()
                fieldLabel("状态")
                RBSegmentedChoice(
                    items: Self.statusItems,
                    selection: $status,
                    identifier: "rb.project25.status"
                )
                .disabled(project?.rbIsArchived == true)
                .opacity(project?.rbIsArchived == true ? 0.55 : 1)
                if project?.rbIsArchived == true {
                    Text(verbatim: "项目已归档：要恢复请到项目详情点「恢复项目」，归档状态不在这里改。")
                        .scaledFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if missingRequired {
                    Text(verbatim: "请先填写项目名称和分类。")
                        .scaledFont(.caption)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func manageCard(_ project: RBProjectSummary) -> some View {
        RBCardBox(padding: 0) {
            VStack(spacing: 0) {
                if !project.rbIsArchived {
                    manageRow(
                        icon: "archivebox",
                        title: "归档项目…",
                        subtitle: "收进「已归档」，随时能恢复；事项与录音都保留",
                        tint: nil
                    ) {
                        requestDeleteOrArchive(project)
                    }
                    .accessibilityIdentifier("rb.project25.archive")
                    Divider().padding(.leading, 16)
                }
                manageRow(
                    icon: "trash",
                    title: "删除项目…",
                    subtitle: "删除只解除项目容器与归属，录音本身不删",
                    tint: .red
                ) {
                    requestDeleteOrArchive(project)
                }
                .accessibilityIdentifier("rb.project25.delete")
            }
        }
    }

    private func manageRow(
        icon: String,
        title: String,
        subtitle: String,
        tint: Color?,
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
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableButtonStyle())
        .disabled(saving)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(verbatim: text)
            .scaledFont(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    private var saveBar: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 10) {
                RBQuietButton(
                    title: "取消",
                    tint: .secondary,
                    isDisabled: saving,
                    identifier: "rb.project25.cancel"
                ) {
                    close()
                }
                RBPrimaryButton(
                    title: saving ? "保存中…" : "保存",
                    systemImage: "checkmark",
                    isDisabled: !canSave,
                    identifier: "rb.project25.save"
                ) {
                    save()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .background(.ultraThinMaterial)
    }

    // MARK: - 动作

    private func close() {
        if let onCancel {
            onCancel()
        } else {
            dismiss()
        }
    }

    private func finish(_ savedName: String) {
        if let onSaved {
            onSaved(savedName)
        } else {
            dismiss()
        }
    }

    private func requestDeleteOrArchive(_ target: RBProjectSummary) {
        if let onRequestDelete {
            onRequestDelete(target)
        } else {
            localDeleteTarget = target
        }
    }

    private func save() {
        guard canSave else { return }
        Task { @MainActor in await performSave() }
    }

    private func performSave() async {
        guard canSave else { return }
        let newName = rbProjectTrimmed(name)
        let newCategory = rbProjectTrimmed(category)
        let newGoal = rbProjectTrimmed(goal)
        let newNext = rbProjectTrimmed(nextAction)
        saving = true
        errorText = nil
        defer { saving = false }
        if let project {
            await saveEdit(project, newName: newName, newCategory: newCategory, newGoal: newGoal, newNext: newNext)
        } else {
            await saveCreate(newName: newName, newCategory: newCategory, newGoal: newGoal, newNext: newNext)
        }
    }

    private func saveEdit(
        _ project: RBProjectSummary,
        newName: String,
        newCategory: String,
        newGoal: String,
        newNext: String
    ) async {
        let categoryChange = newCategory != rbProjectTrimmed(project.category ?? "") ? newCategory : nil
        let statusChange: String? = {
            guard !project.rbIsArchived else { return nil }
            return status == project.status ? nil : status
        }()
        let goalChange = newGoal != rbProjectTrimmed(project.goal ?? "") ? newGoal : nil
        let nextChange = newNext != rbProjectTrimmed(project.nextAction ?? "") ? newNext : nil

        if categoryChange != nil || statusChange != nil || goalChange != nil || nextChange != nil {
            do {
                _ = try await RBProjectAPI.patchProject(
                    id: project.id,
                    category: categoryChange,
                    status: statusChange,
                    goal: goalChange,
                    nextAction: nextChange
                )
            } catch is CancellationError {
                return
            } catch {
                errorText = RBProjectErrorText.message(for: error)
                return
            }
        }

        if newName != rbProjectTrimmed(project.name) {
            do {
                _ = try await RBProjectAPI.renameProject(id: project.id, name: newName)
            } catch is CancellationError {
                return
            } catch {
                errorText = RBProjectErrorText.message(for: error)
                return
            }
        }
        finish(newName)
    }

    private func saveCreate(
        newName: String,
        newCategory: String,
        newGoal: String,
        newNext: String
    ) async {
        let created: RBProjectSummary
        do {
            created = try await RBProjectAPI.createProject(
                name: newName,
                category: newCategory,
                goal: newGoal
            )
        } catch is CancellationError {
            return
        } catch {
            errorText = RBProjectErrorText.message(for: error)
            return
        }

        let statusToSave: String? = status == "active" ? nil : status
        let nextToSave: String? = newNext.isEmpty ? nil : newNext
        if statusToSave != nil || nextToSave != nil {
            do {
                _ = try await RBProjectAPI.patchProject(
                    id: created.id,
                    status: statusToSave,
                    nextAction: nextToSave
                )
            } catch is CancellationError {
                finish(newName)
                return
            } catch {
                errorText = "项目已创建，但状态 / 下一步没保存上："
                    + RBProjectErrorText.message(for: error)
                return
            }
        }
        finish(newName)
    }
}

private func rbProjectTrimmed(_ text: String) -> String {
    text.trimmingCharacters(in: .whitespacesAndNewlines)
}
