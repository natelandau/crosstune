#if os(iOS)
    import CrosstuneDesign
    import SwiftUI

    /// A page that opens from the review, on iPhone and iPad: one tune, or the values for all of
    /// them. Its changes apply at once, so Done only goes back to the same place in the list.
    struct ReviewDetailPage: View {
        let page: ImportPage
        let review: ReviewSession
        let model: ImportModel
        let returnKey: HeldReturnKey

        var body: some View {
            content
                .modifier(ShowsImportFailure(model: model))
                .navigationTitle(page.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ConfirmToolbarItem {
                        Button(RecordSheetModel.done, action: model.closeReviewDetail)
                            .modifier(
                                DiscardQuestion(
                                    model: model, returnKey: returnKey, isOnShow: model.page.isReviewDetail))
                    }
                }
        }

        @ViewBuilder private var content: some View {
            if case .editTune(let row) = page {
                EditFoundTunePage(review: review, row: row)
                    .environment(model.photos)
            } else {
                SetForAllPage(review: review)
            }
        }
    }
#endif
