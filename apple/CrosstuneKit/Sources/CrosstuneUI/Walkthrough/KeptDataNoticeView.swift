import CrosstuneDesign
import SwiftUI

/// One kind of kept folder on the signed-out page, named by no account, with Review.
struct KeptDataNoticeView: View {
    let notice: KeptDataNotice
    let notices: KeptDataNotices

    @Environment(\.spacing) private var spacing

    var body: some View {
        VStack(spacing: spacing(4)) {
            Text(notice.text)
                .font(.platform(.footnote))
                .foregroundStyle(.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(SignedOutCopy.review) { Task { await notices.review(notice) } }
                .buttonStyle(.text)
                .disabled(notices.isConfirmingOwner)
                .accessibilityLabel(notice.reviewAccessibilityLabel)
                // Voice Control users say the word they see, so it stays a name for the button.
                .accessibilityInputLabels([SignedOutCopy.review, notice.reviewAccessibilityLabel])
        }
    }
}
