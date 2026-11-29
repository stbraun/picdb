// The Help window: topics in a sidebar, searchable. Opened from the Help
// menu (⌘?) and from the ? buttons next to some controls.

import Observation
import SwiftUI

/// Topic the Help window shows; set before opening it to jump to a topic.
@MainActor @Observable
public final class HelpNavigator {
    public static let shared = HelpNavigator()
    var topic: HelpTopic? = .gettingStarted
}

public struct HelpView: View {
    public static let windowID = "help"

    @Bindable private var navigator = HelpNavigator.shared
    @State private var query = ""

    public init() {}

    public var body: some View {
        NavigationSplitView {
            List(HelpTopic.allCases.filter { $0.matches(query) }, selection: $navigator.topic) {
                Label($0.title, systemImage: $0.symbol).tag($0)
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
            .overlay {
                if !HelpTopic.allCases.contains(where: { $0.matches(query) }) {
                    ContentUnavailableView.search(text: query)
                }
            }
        } detail: {
            if let topic = navigator.topic {
                HelpPage(topic: topic)
            } else {
                ContentUnavailableView("Choose a topic", systemImage: "questionmark.circle")
            }
        }
        .searchable(text: $query, placement: .sidebar, prompt: "Search Help")
        .onChange(of: query) {
            // Keep a matching topic selected while searching.
            if let topic = navigator.topic, topic.matches(query) { return }
            navigator.topic = HelpTopic.allCases.first { $0.matches(query) }
        }
        .frame(minWidth: 720, minHeight: 480)
    }
}

struct HelpPage: View {
    let topic: HelpTopic

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label(topic.title, systemImage: topic.symbol)
                    .font(.largeTitle.bold())
                ForEach(topic.sections, id: \.self) { section in
                    VStack(alignment: .leading, spacing: 8) {
                        if let heading = section.heading {
                            Text(heading).font(.title2.bold()).padding(.top, 4)
                        }
                        ForEach(section.paragraphs, id: \.self) { paragraph in
                            Text(Self.markdown(paragraph))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                if topic == .shortcuts { ShortcutTable() }
            }
            .textSelection(.enabled)
            .frame(maxWidth: 640, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(topic)  // start each page at the top
    }

    static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

struct ShortcutTable: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            ForEach(HelpContent.shortcuts, id: \.self) { group in
                VStack(alignment: .leading, spacing: 6) {
                    Text(group.title).font(.title2.bold())
                    Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 6) {
                        ForEach(group.entries, id: \.self) { shortcut in
                            GridRow {
                                Text(shortcut.keys)
                                    .fontWeight(.medium)
                                    .gridColumnAlignment(.trailing)
                                    .frame(minWidth: 150, alignment: .trailing)
                                Text(shortcut.action)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A round ? button that opens the Help window on `topic`.
struct HelpButton: View {
    let topic: HelpTopic
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HelpLink {
            HelpNavigator.shared.topic = topic
            openWindow(id: HelpView.windowID)
        }
        .help("Help on \(topic.title)")
    }
}
