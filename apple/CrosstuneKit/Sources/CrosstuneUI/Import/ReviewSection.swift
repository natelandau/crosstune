import CrosstuneDesign
import SwiftUI

/// One group of the review, in each platform's form: the note is a footer on iPhone and iPad, and
/// goes under the heading on the Mac.
struct ReviewSection<Content: View, Accessory: View>: View {
    private let title: String?
    private let note: String?
    private let accessory: Accessory
    private let content: Content

    init(
        _ title: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.note = note
        self.accessory = accessory()
        self.content = content()
    }

    var body: some View {
        #if os(macOS)
            MacFormSection(title, subtitle: note) {
                content
            } accessory: {
                accessory
            }
        #else
            Section {
                content
            } header: {
                if title != nil || Accessory.self != EmptyView.self {
                    HStack(alignment: .firstTextBaseline) {
                        if let title { Text(title) }
                        Spacer(minLength: 0)
                        accessory
                    }
                }
            } footer: {
                if let note { Text(note) }
            }
        #endif
    }
}

extension ReviewSection where Accessory == EmptyView {
    init(_ title: String? = nil, note: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, note: note, content: content) { EmptyView() }
    }
}

/// What a question asks, over the group that answers it: the reason in bold, then the question.
struct ReviewQuestion: View {
    let reasons: [String]
    let question: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(reasons, id: \.self) { reason in
                Text(reason).fontWeight(.semibold)
            }
            Text(question)
        }
        .font(PageStyle.body)
        .foregroundStyle(.textPrimary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
