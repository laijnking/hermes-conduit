//
//  RBHubView.swift
//  Conduit
//
//  第 1 tab「收件箱/任务」容器：按来源分段（录音豆 / Hermes），不合并数据模型。
//  录音豆下分「收件箱(03) | 任务(05)」；Hermes 下分「Inbox | Tasks」，
//  直接复用现有 V2InboxPageGate / V2TasksViewGate。
//

import SwiftUI

enum RBHubStrings {
    static let hubTitle = "收件箱/任务"
    static let beanSource = "录音豆"
    static let hermesSource = "Hermes"
    static let beanInbox = "收件箱"
    static let beanTasks = "任务"
    static let hermesInbox = "Inbox"
    static let hermesTasks = "Tasks"
}

struct RBHubSegmentItem<Value: Hashable>: Identifiable {
    let value: Value
    let title: String
    var badge: String? = nil
    var showsDot: Bool = false

    var id: Value { value }
}

/// 带数字角标/圆点的分段条（Hub 专用；容器与逐项都带无障碍标识）。
struct RBHubSegmentedBar<Value: Hashable>: View {
    let items: [RBHubSegmentItem<Value>]
    @Binding var selection: Value
    let identifier: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items) { item in
                segmentButton(item)
            }
        }
        .padding(4)
        .conduitGlassControl(cornerRadius: 16, interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func segmentButton(_ item: RBHubSegmentItem<Value>) -> some View {
        let selected = selection == item.value
        return Button {
            selection = item.value
        } label: {
            HStack(spacing: 5) {
                Text(verbatim: item.title)
                    .scaledFont(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                if let badge = item.badge, !badge.isEmpty {
                    Text(verbatim: badge)
                        .scaledFont(.caption2.weight(.semibold))
                        .foregroundStyle(selected ? Color.conduitAccent : Color.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            (selected ? Color.conduitAccent : Color.secondary).opacity(0.14),
                            in: Capsule()
                        )
                } else if item.showsDot {
                    Circle()
                        .fill(Color.conduitAccent)
                        .frame(width: 6, height: 6)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? Color.primary.opacity(0.12) : Color.clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressableButtonStyle())
        .accessibilityLabel(Text(verbatim: item.title))
        .accessibilityValue(Text(verbatim: item.badge ?? ""))
        .accessibilityIdentifier(identifier + "." + "\(item.value)")
    }
}

struct RBHubView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var inboxStore = RBInboxStore.shared
    @ObservedObject private var tasksStore = RBTasksStore.shared

    enum Source: String, Hashable {
        case recordingBean
        case hermes
    }

    enum BeanSegment: String, Hashable {
        case inbox
        case tasks
    }

    enum HermesSegment: String, Hashable {
        case inbox
        case tasks
    }

    @State private var source: Source = .recordingBean
    @State private var beanSegment: BeanSegment = .inbox
    @State private var hermesSegment: HermesSegment = .inbox

    private var beanUnreadBadge: String? {
        inboxStore.globalUnread > 0 ? String(inboxStore.globalUnread) : nil
    }

    private var hermesUnreadBadge: String? {
        appState.inboxUnreadTotal > 0 ? String(appState.inboxUnreadTotal) : nil
    }

    private var beanTaskBadge: String? {
        tasksStore.openCount > 0 ? String(tasksStore.openCount) : nil
    }

    private var sourceItems: [RBHubSegmentItem<Source>] {
        [
            RBHubSegmentItem(
                value: .recordingBean,
                title: RBHubStrings.beanSource,
                badge: beanUnreadBadge,
                showsDot: inboxStore.globalUnread > 0 || tasksStore.openCount > 0
            ),
            RBHubSegmentItem(
                value: .hermes,
                title: RBHubStrings.hermesSource,
                badge: hermesUnreadBadge,
                showsDot: appState.inboxHasUnread
            ),
        ]
    }

    private var beanItems: [RBHubSegmentItem<BeanSegment>] {
        [
            RBHubSegmentItem(value: .inbox, title: RBHubStrings.beanInbox, badge: beanUnreadBadge),
            RBHubSegmentItem(value: .tasks, title: RBHubStrings.beanTasks, badge: beanTaskBadge),
        ]
    }

    private var hermesItems: [RBHubSegmentItem<HermesSegment>] {
        [
            RBHubSegmentItem(
                value: .inbox,
                title: RBHubStrings.hermesInbox,
                badge: hermesUnreadBadge,
                showsDot: appState.inboxHasUnread
            ),
            RBHubSegmentItem(value: .tasks, title: RBHubStrings.hermesTasks),
        ]
    }

    var body: some View {
        ZStack {
            RBScreenBackdrop()
            VStack(spacing: 8) {
                RBHubSegmentedBar(items: sourceItems, selection: $source, identifier: "hub.source")
                    .padding(.horizontal, RBUI.pagePadding)

                switch source {
                case .recordingBean:
                    RBHubSegmentedBar(
                        items: beanItems,
                        selection: $beanSegment,
                        identifier: "hub.bean.segment"
                    )
                    .padding(.horizontal, RBUI.pagePadding)
                    beanContent
                case .hermes:
                    RBHubSegmentedBar(
                        items: hermesItems,
                        selection: $hermesSegment,
                        identifier: "hub.hermes.segment"
                    )
                    .padding(.horizontal, RBUI.pagePadding)
                    hermesContent
                }
            }
            .padding(.top, 8)
        }
        .navigationTitle(Text(verbatim: RBHubStrings.hubTitle))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await inboxStore.refreshUnread()
            await tasksStore.refreshOpenCount()
        }
        .onChange(of: source) { _, _ in
            Task {
                await inboxStore.refreshUnread()
                await tasksStore.refreshOpenCount()
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rb.screen.01.hub")
    }

    @ViewBuilder
    private var beanContent: some View {
        switch beanSegment {
        case .inbox:
            RBInboxView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .tasks:
            RBTasksView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private var hermesContent: some View {
        switch hermesSegment {
        case .inbox:
            V2InboxPageGate(appState: appState)
                .equatable()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .tasks:
            V2TasksViewGate(appState: appState)
                .equatable()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
