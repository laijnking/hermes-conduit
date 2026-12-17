//
//  RBProjectsView.swift
//  Conduit
//
//  屏 24「全部项目」：列表 / 本地搜索 / 进行中与已归档分组 / 新建（25）/
//  行内进入详情（15）/ 左滑编辑或删除（25/26）。
//

import SwiftUI

struct RBProjectsView: View {
    private let initialQuery: String

    @State private var query: String
    @State private var projects: [RBProjectSummary] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var hasLoadedOnce = false
    @State private var sheet: RBProjectsSheet?
    @State private var pendingDelete: RBProjectSummary?
    @State private var noticeText: String?

    init(initialQuery: String = "") {
        self.initialQuery = initialQuery
        _query = State(initialValue: initialQuery)
    }

    private enum RBProjectsSheet: Identifiable {
        case create
        case edit(RBProjectSummary)
        case delete(RBProjectSummary)

        var id: String {
            switch self {
            case .create:
                return "create"
            case .edit(let project):
                return "edit-" + project.id
            case .delete(let project):
                return "delete-" + project.id
            }
        }
    }

    private struct RBProjectGroup: Identifiable {
        let title: String
        let items: [RBProjectSummary]
        var id: String { title }
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(spacing: 0) {
                topBar
                if let errorText, !projects.isEmpty {
                    RBErrorBanner(
                        message: errorText,
                        onRetry: { Task { @MainActor in await load() } },
                        identifier: "rb.projects.error"
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
                content
            }
        }
        .navigationTitle(Text(verbatim: "全部项目"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    sheet = .create
                } label: {
                    Label {
                        Text(verbatim: "新建")
                    } icon: {
                        Image(systemName: "plus")
                    }
                }
                .accessibilityIdentifier("rb.entry.projectNew")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.24")
        .task {
            if !hasLoadedOnce { await load() }
        }
        .onAppear {
            guard hasLoadedOnce else { return }
            Task { @MainActor in await load(quiet: true) }
        }
        .sheet(item: $sheet, onDismiss: reopenDeleteIfNeeded) { item in
            sheetContent(item)
        }
    }

    // MARK: - 顶栏

    private var topBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                RBInputField(
                    placeholder: "搜项目名、分类、目标、下一步",
                    text: $query,
                    identifier: "rb.projects.search"
                )
                RBQuietButton(
                    title: "刷新",
                    systemImage: "arrow.clockwise",
                    isDisabled: isLoading,
                    identifier: "rb.projects.refresh"
                ) {
                    Task { @MainActor in await load(quiet: true) }
                }
            }
            HStack(spacing: 8) {
                Text(verbatim: countNote)
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if isLoading {
                    ProgressView().controlSize(.small)
                }
                if let noticeText {
                    Text(verbatim: noticeText)
                        .scaledFont(.caption.weight(.semibold))
                        .foregroundStyle(Color.conduitAccent)
                        .lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    private var countNote: String {
        if projects.isEmpty {
            return isLoading ? "正在载入项目…" : "0 个项目"
        }
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(projects.count) 个项目"
        }
        return "显示 \(filteredProjects.count) / \(projects.count) 个"
    }

    // MARK: - 内容四态

    @ViewBuilder
    private var content: some View {
        if projects.isEmpty {
            if isLoading || (!hasLoadedOnce && errorText == nil) {
                RBStateView(kind: .loading, title: "正在载入项目…", identifier: "rb.projects.loading")
                    .padding(.horizontal, 16)
                Spacer(minLength: 0)
            } else if let errorText {
                RBStateView(
                    kind: .error,
                    title: "项目没载入成功",
                    message: errorText,
                    actionTitle: "重试",
                    action: { Task { @MainActor in await load() } },
                    identifier: "rb.projects.error"
                )
                .padding(.horizontal, 16)
                Spacer(minLength: 0)
            } else {
                RBStateView(
                    kind: .empty,
                    title: "还没有项目",
                    message: "新建一个项目，把相关的录音和待办收在一起。",
                    actionTitle: "新建项目",
                    action: { sheet = .create },
                    identifier: "rb.projects.empty"
                )
                .padding(.horizontal, 16)
                Spacer(minLength: 0)
            }
        } else if groups.isEmpty {
            RBStateView(
                kind: .empty,
                title: "没有匹配的项目",
                message: "换个关键词试试，或清空搜索。",
                actionTitle: "清空搜索",
                action: { query = "" },
                identifier: "rb.projects.searchEmpty"
            )
            .padding(.horizontal, 16)
            Spacer(minLength: 0)
        } else {
            projectsList
        }
    }

    private var projectsList: some View {
        List {
            ForEach(groups) { group in
                Section {
                    ForEach(group.items) { project in
                        projectRow(project)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text(verbatim: group.title)
                            .scaledFont(.subheadline.weight(.semibold))
                        Text(verbatim: "\(group.items.count) 个")
                            .scaledFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .textCase(nil)
                    .padding(.top, 4)
                }
            }
            Section {
                Text(verbatim: "左滑一行可编辑或删除；删除只解除项目容器与归属，录音本身不删。")
                    .scaledFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listSectionSpacing(12)
        .refreshable { await load(quiet: true) }
    }

    private func projectRow(_ project: RBProjectSummary) -> some View {
        NavigationLink {
            RBProjectDetailView(projectId: project.id)
        } label: {
            RBProjectListRow(project: project)
        }
        .buttonStyle(PressableButtonStyle())
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityIdentifier("rb.projects.row.\(project.id)")
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                sheet = .delete(project)
            } label: {
                Label {
                    Text(verbatim: "删除")
                } icon: {
                    Image(systemName: "trash")
                }
            }
            Button {
                sheet = .edit(project)
            } label: {
                Label {
                    Text(verbatim: "编辑")
                } icon: {
                    Image(systemName: "pencil")
                }
            }
            .tint(Color.conduitAccent)
        }
        .contextMenu {
            Button {
                sheet = .edit(project)
            } label: {
                Label {
                    Text(verbatim: "编辑项目")
                } icon: {
                    Image(systemName: "pencil")
                }
            }
            Button(role: .destructive) {
                sheet = .delete(project)
            } label: {
                Label {
                    Text(verbatim: "删除 / 归档项目")
                } icon: {
                    Image(systemName: "trash")
                }
            }
        }
    }

    // MARK: - 分组/过滤

    private var filteredProjects: [RBProjectSummary] {
        let key = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !key.isEmpty else { return projects }
        return projects.filter { project in
            let haystack = [
                project.name,
                project.category ?? "",
                project.goal ?? "",
                project.nextAction ?? ""
            ]
            .joined(separator: " ")
            .lowercased()
            return haystack.contains(key)
        }
    }

    private var groups: [RBProjectGroup] {
        let filtered = filteredProjects
        let active = filtered.filter { !$0.rbIsArchived }
        let archived = filtered.filter { $0.rbIsArchived }
        var result: [RBProjectGroup] = []
        if !active.isEmpty {
            result.append(RBProjectGroup(title: "进行中", items: sortedByActivity(active)))
        }
        if !archived.isEmpty {
            result.append(RBProjectGroup(title: "已归档", items: sortedByActivity(archived)))
        }
        return result
    }

    private func sortedByActivity(_ items: [RBProjectSummary]) -> [RBProjectSummary] {
        items.sorted { lhs, rhs in
            if lhs.counts.itemOverdue != rhs.counts.itemOverdue {
                return lhs.counts.itemOverdue > rhs.counts.itemOverdue
            }
            let left = lhs.rbRecentActivityAt ?? .distantPast
            let right = rhs.rbRecentActivityAt ?? .distantPast
            if left != right { return left > right }
            return lhs.id < rhs.id
        }
    }

    // MARK: - 弹层

    @ViewBuilder
    private func sheetContent(_ item: RBProjectsSheet) -> some View {
        switch item {
        case .create:
            RBProjectEditView(
                onCancel: { sheet = nil },
                onSaved: { name in
                    sheet = nil
                    noticeText = "已新建「\(name)」"
                    Task { @MainActor in await load(quiet: true) }
                }
            )
        case .edit(let project):
            RBProjectEditView(
                project: project,
                onCancel: { sheet = nil },
                onSaved: { name in
                    sheet = nil
                    noticeText = "已保存「\(name)」"
                    Task { @MainActor in await load(quiet: true) }
                },
                onRequestDelete: { target in
                    pendingDelete = target
                    sheet = nil
                }
            )
        case .delete(let project):
            RBProjectDeleteSheet(
                project: project,
                onCancel: { sheet = nil },
                onDeleted: { result in
                    sheet = nil
                    let unmounted = result.unmounted ?? 0
                    noticeText = unmounted > 0
                        ? "已删除项目，\(unmounted) 条录音都还在"
                        : "已删除项目，录音都还在"
                    Task { @MainActor in await load(quiet: true) }
                },
                onArchived: { name in
                    sheet = nil
                    noticeText = "已归档「\(name)」，随时能恢复"
                    Task { @MainActor in await load(quiet: true) }
                }
            )
        }
    }

    /// 25 里的删除/归档入口关掉编辑层后，再开 26 的确认层（同一个 sheet 槽位错开一帧）。
    private func reopenDeleteIfNeeded() {
        guard let target = pendingDelete else { return }
        pendingDelete = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            sheet = .delete(target)
        }
    }

    // MARK: - 加载

    private func load(quiet: Bool = false) async {
        if isLoading { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let result = try await RBProjectAPI.projects(status: "all")
            projects = result
            errorText = nil
            hasLoadedOnce = true
        } catch is CancellationError {
            return
        } catch {
            hasLoadedOnce = true
            errorText = RBProjectErrorText.message(for: error)
        }
    }
}

// MARK: - 项目行

private struct RBProjectListRow: View {
    let project: RBProjectSummary

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(String(project.name.prefix(1)))
                    .scaledFont(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.conduitAccent)
                    .frame(width: 26, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.conduitAccent.opacity(0.12))
                    )
                    .accessibilityHidden(true)
                Text(verbatim: project.name.isEmpty ? "（未命名）" : project.name)
                    .scaledFont(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let category = project.category, !category.isEmpty {
                    RBBadgeView(text: category, tint: .secondary)
                }
                if project.counts.itemOverdue > 0 {
                    RBBadgeView(text: "逾期 \(project.counts.itemOverdue)", tint: .orange)
                }
                Spacer(minLength: 4)
                RBProjectStatusBadge(project: project)
            }
            Text(verbatim: subline)
                .scaledFont(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
    }

    private var subline: String {
        var parts: [String] = []
        parts.append("\(project.counts.records) 条录音")
        parts.append("\(project.counts.todoCount) 件待办")
        if let next = project.rbNextActionText {
            parts.append("下一步：\(next)")
        } else if let goal = project.rbGoalText {
            parts.append(goal)
        }
        if let day = RBProjectFormat.activityDay(project.rbRecentActivityAt) {
            parts.append("最近 \(day)")
        }
        return parts.joined(separator: " · ")
    }
}
