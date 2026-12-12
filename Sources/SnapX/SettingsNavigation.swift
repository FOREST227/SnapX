import SwiftUI

enum SettingsTabPage: String, CaseIterable, Identifiable {
    case capture
    case workflowAndPin
    case shortcuts
    case generalAndPrivacy

    var id: String { rawValue }

    var title: String {
        switch self {
        case .capture: "截图与取色"
        case .workflowAndPin: "标注与钉图"
        case .shortcuts: "快捷键"
        case .generalAndPrivacy: "通用与隐私"
        }
    }

    var icon: String {
        switch self {
        case .capture: "viewfinder"
        case .workflowAndPin: "pin"
        case .shortcuts: "command"
        case .generalAndPrivacy: "hand.raised"
        }
    }
}

/// Keep both comparison cards wide enough to read without shrinking Chinese labels.
struct SettingsPaneLayout {
    static let sidebarWidth: CGFloat = 200
    static let minimumColumnWidth: CGFloat = 200
    static let columnSpacing: CGFloat = 12
    static let minimumSplitWidth = sidebarWidth + 2 * (minimumColumnWidth + AppPanelStyle.padding) + columnSpacing

    let width: CGFloat
    var showsSidebar: Bool { width >= Self.minimumSplitWidth }
    var padding: CGFloat { width >= 720 ? 30 : AppPanelStyle.padding }
}

struct SettingsSidebar: View {
    @Binding var selection: SettingsTabPage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var tabHighlightNamespace

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SettingsWindowDragArea().frame(height: 39).accessibilityHidden(true)
            HStack(spacing: 9) {
                SnapXMark()
                Text("SnapX").font(.system(size: 18, weight: .bold))
            }
            .padding(8).padding(.bottom, 13)
            ForEach(SettingsTabPage.allCases) { tab in
                let selected = selection == tab
                Button { selection = tab } label: {
                    HStack(spacing: 11) {
                        Image(systemName: tab.icon).frame(width: 22).accessibilityHidden(true)
                        Text(tab.title).fontWeight(.medium)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12).frame(height: 38)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .background {
                        if selected {
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(AppPanelStyle.opticalPrimarySolid)
                                .matchedGeometryEffect(id: "activeSettingsTab", in: tabHighlightNamespace)
                        }
                    }
                    .contentShape(.rect(cornerRadius: 11))
                }
                .buttonStyle(.plain)
                .modifier(MenuHoverHighlight(color: .primary.opacity(0.06), radius: 11))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
        .padding(14).prismSidebar(width: SettingsPaneLayout.sidebarWidth)
        .animation(AppMotion.quick(reduceMotion), value: selection)
    }
}

struct SettingsPageHeading: View {
    @Binding var selection: SettingsTabPage
    let layout: SettingsPaneLayout

    var body: some View {
        HStack {
            if layout.showsSidebar {
                Text(selection.title).font(.system(size: 24, weight: .semibold))
                    .accessibilityAddTraits(.isHeader).allowsHitTesting(false)
            } else {
                Menu {
                    Picker("设置页面", selection: $selection) {
                        ForEach(SettingsTabPage.allCases) { tab in
                            Label(tab.title, systemImage: tab.icon).tag(tab)
                        }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Label(selection.title, systemImage: selection.icon).font(.headline)
                }
                .menuStyle(.borderlessButton).fixedSize()
                .accessibilityLabel("切换设置页面").accessibilityValue(selection.title)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, layout.showsSidebar ? layout.padding : 88)
        .padding(.top, layout.showsSidebar ? 13 : 0)
        .frame(height: layout.showsSidebar ? 75 : 56)
        .background(SettingsWindowDragArea().accessibilityHidden(true))
    }
}
