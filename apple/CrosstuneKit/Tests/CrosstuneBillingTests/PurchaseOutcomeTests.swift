import CrosstuneDiagnostics
@_spi(Testing) import CrosstuneTestSupport
import Foundation
import RevenueCat
import Testing

@testable import CrosstuneBilling

@Test(
    arguments: [
        (.purchaseCancelledError, .cancelled, .failed),
        (.paymentPendingError, .pending, .failed),
        (.receiptAlreadyInUseError, .otherAccount, .otherAccount),
        (.networkError, .failed, .failed),
        (.offlineConnectionError, .failed, .failed),
        (.storeProblemError, .failed, .failed),
        (.productAlreadyPurchasedError, .failed, .failed),
    ] as [(ErrorCode, PurchaseResult, RestoreResult)])
func aStoreErrorBecomesItsOutcome(code: ErrorCode, purchase: PurchaseResult, restore: RestoreResult) {
    #expect(purchaseResult(for: code) == purchase)
    #expect(restoreResult(for: code) == restore)
}

@Test func readsTheCodeFromTheBridgedErrorTheSDKThrows() {
    let thrown = NSError(domain: ErrorCode.errorDomain, code: ErrorCode.paymentPendingError.rawValue)
    #expect(errorCode(of: thrown) == .paymentPendingError)
    #expect(errorCode(of: ErrorCode.receiptAlreadyInUseError) == .receiptAlreadyInUseError)
    #expect(errorCode(of: URLError(.notConnectedToInternet)) == nil)
}

@MainActor
struct PurchaseDiagnosticsTests {
    private let sink = RecordingDiagnosticsSink()

    @Test(arguments: [ErrorCode.purchaseCancelledError, .paymentPendingError, .receiptAlreadyInUseError])
    func aBuyersOutcomeReportsNothing(_ code: ErrorCode) {
        _ = failedPurchase(code, diagnostics: sink.client)
        _ = failedRestore(code, diagnostics: sink.client)
        #expect(sink.reports.isEmpty)
    }

    @Test(arguments: [ErrorCode.networkError, .offlineConnectionError])
    func anOfflineStoreReportsNothing(_ code: ErrorCode) {
        #expect(failedPurchase(code, diagnostics: sink.client) == .failed)
        #expect(failedRestore(code, diagnostics: sink.client) == .failed)
        #expect(sink.reports.isEmpty)
    }

    @Test func anUnknownPurchaseErrorReportsOnce() {
        let result = failedPurchase(URLError(.timedOut), diagnostics: sink.client)
        #expect(result == .failed)
        #expect(sink.reports.map(\.area) == [.purchase])
    }

    @Test func aStoreProblemReportsOnceUnderRestore() {
        let result = failedRestore(ErrorCode.storeProblemError, diagnostics: sink.client)
        #expect(result == .failed)
        #expect(sink.reports.map(\.area) == [.restore])
    }
}
