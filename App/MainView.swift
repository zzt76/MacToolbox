import SwiftUI
import ToolKit

/// The main window: the tools in a sidebar, the chosen one on the right.
struct MainView: View {
    let tools: [any Tool]
    @AppStorage("selectedTool") private var selection: String?
    @State private var search = ""

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                ForEach(visibleTools, id: \.id) { tool in
                    ToolRow(tool: tool).tag(tool.id)
                }
            }
            .searchable(text: $search, placement: .sidebar, prompt: "Search")
            .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 300)
            .overlay {
                if visibleTools.isEmpty {
                    ContentUnavailableView.search(text: search)
                }
            }
        } detail: {
            if let tool = tools.first(where: { $0.id == selection }) {
                tool.makeView()
                    .id(tool.id)
                    .navigationTitle(tool.name)
            } else {
                ContentUnavailableView("Choose a Tool", systemImage: "wrench.and.screwdriver")
                    .navigationTitle("MacToolbox")
            }
        }
        .onAppear {
            if !tools.contains(where: { $0.id == selection }) { selection = tools.first?.id }
        }
    }

    private var visibleTools: [any Tool] {
        tools.filter { ToolSearch.matches(search, [$0.name, $0.summary]) }
    }
}

private struct ToolRow: View {
    let tool: any Tool

    var body: some View {
        HStack {
            Label {
                Text(tool.name)
            } icon: {
                ToolIcon(tool, size: 22)
            }
            Spacer()
            if let switchable = tool as? any SwitchableTool, switchable.isOn {
                Circle()
                    .fill(.green)
                    .frame(width: 7, height: 7)
                    .help("On")
                    .accessibilityLabel("On")
            }
        }
    }
}
