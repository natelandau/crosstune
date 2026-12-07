import CrosstuneStore
import Foundation
import os

private let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "device-sign-in")

/// Where a sign-in from the device catalog stands: a person who used the app without an account
/// signed in, and the device's tunes are on their way into the account.
public enum DeviceSignInStep: Equatable, Sendable {
    /// Reading whether the device catalog already belongs to a copy, which decides whether the
    /// person is asked at all. Nothing shows meanwhile.
    case opening
    /// Waiting for the account's first pull. The account's catalog stays hidden, so nothing is
    /// added to it before the choice and Cancel sign-in loses nothing.
    case pulling
    /// Both the device and the account hold content, so the person chooses what happens to the
    /// device's.
    case choosing(device: CatalogContentCounts, account: CatalogContentCounts)
    /// The device catalog is being copied into the account.
    case copying
    /// The choice is made. The account's catalog shows, and the device catalog goes once the
    /// server holds everything the copy gave the account.
    case done

    /// Whether the account's catalog waits behind this step.
    public var isBeforeChoice: Bool {
        switch self {
        case .opening, .pulling, .choosing: true
        case .copying, .done: false
        }
    }
}

/// The copy of the device catalog into one account: the device catalog's own store, opened beside
/// the account's, and the steps that run on it one at a time.
@MainActor
final class DeviceCopy {
    let accountUserID: String
    /// Nil until it opens, and again once the copy finished and deleted the catalog.
    var device: CrosstuneStore?
    /// Whether the device catalog belongs to this account's copy, so the copy runs without asking.
    var isBound = false
    /// Whether a copy ran in this session, so each sync after it checks whether the copy settled.
    var hasCopied = false
    /// Whether the person chose to add or delete the device's tunes, so a second choice does nothing.
    var isChosen = false
    /// Whether Cancel sign-in is under way, so no step copies, binds, or restores meanwhile.
    var isCancelling = false
    /// Whether the person can still choose or cancel: neither has happened yet.
    var awaitsChoice: Bool { !isChosen && !isCancelling }
    /// The latest step. Each waits for the one before it.
    private(set) var work: Task<Void, Never>?

    init(accountUserID: String) {
        self.accountUserID = accountUserID
    }

    func enqueue(_ step: @escaping @MainActor () async -> Void) {
        let previous = work
        work = Task {
            await previous?.value
            await step()
        }
    }
}

extension AccountSession {
    /// Copies the device catalog into the signed-in account. Call when the person chose Add them.
    public func addDeviceTunes() {
        guard case .choosing = deviceSignIn, let copy = deviceCopy, copy.awaitsChoice else { return }
        copy.isChosen = true
        deviceSignIn = .copying
        copy.enqueue { [weak self] in
            guard let self, deviceCopy === copy, let device = copy.device, let account = store,
                account.userID == copy.accountUserID
            else { return }
            await runCopy(copy, device: device, account: account)
        }
    }

    /// Deletes the device catalog without copying it, and opens the account alone. Call only once
    /// the person confirmed the second ask, since the device's tunes exist nowhere else.
    public func deleteDeviceTunes() async {
        guard let step = deviceSignIn, case .choosing = step, let copy = deviceCopy, copy.awaitsChoice else { return }
        copy.isChosen = true
        await copy.work?.value
        guard deviceCopy === copy, let device = copy.device else { return }
        let bought = await boughtWithoutAccount(in: device)
        do {
            try device.close()
        } catch {
            // The store stays open and with the copy, and the person can choose again.
            diagnostics.report(error, area: .account)
            copy.isChosen = false
            deviceSignIn = step
            return
        }
        deviceCopy = nil
        deviceSignIn = .done
        do {
            try CrosstuneStore.clear(userID: CrosstuneStore.deviceStoreID, root: storeRoot, consent: .personConfirmed)
            forgetStartedWithoutAccount()
            userLeft?(CrosstuneStore.deviceStoreID, .personConfirmed)
        } catch {
            // The device catalog stays, unbound, so the next sign-in asks again.
            diagnostics.report(error, area: .account)
        }
        if bought { await restoreDevicePurchase(clearingIn: nil) }
    }

    /// Signs out of the account, clears its catalog on this device, and returns to the device
    /// catalog as it was. Call when the person chose Cancel sign-in, before any choice. An account
    /// catalog that holds work the server lacks, as an edit made offline before the sign-in was
    /// confirmed, stays for the account's next sign-in.
    ///
    /// - Throws: Clerk's error when it could not end the session. Nothing changed then.
    public func cancelSignIn() async throws {
        guard case .signedIn(let userID, confirmed: true) = phase, let copy = deviceCopy,
            copy.accountUserID == userID, !copy.isBound, copy.awaitsChoice
        else { return }
        switch deviceSignIn {
        case .pulling, .choosing: break
        default: return
        }
        // Before any wait, so a pull that lands meanwhile neither copies nor binds the catalog.
        copy.isCancelling = true
        do {
            try await returnToDeviceCatalog(from: userID)
        } catch {
            copy.isCancelling = false
            // A pull that landed meanwhile was set aside.
            if let account = store, account.userID == userID {
                copy.enqueue { [weak self] in await self?.advance(copy, account: account) }
            }
            throw error
        }
    }

    /// Starts the copy of the device catalog into `userID`'s account, whose sign-in is confirmed,
    /// when the device holds a catalog. One bound to another account is left alone.
    func startDeviceCopy(into userID: String) {
        if deviceCopy?.accountUserID == userID { return }
        endDeviceCopy()
        guard deviceCatalogExists else {
            moveLeftoverSharedItemsOnce(into: userID)
            return
        }
        let copy = DeviceCopy(accountUserID: userID)
        deviceCopy = copy
        // A copy bound to this account continues without asking, so the account's catalog shows
        // at once rather than nothing while the catalog opens. An unreadable binding counts as
        // unbound here; opening the catalog reports it.
        if (try? DeviceCatalog.boundUser(root: storeRoot)) != userID { deviceSignIn = .opening }
        // The device catalog's own store may still be closing from the device phase.
        let earlier = storeWork(for: CrosstuneStore.deviceStoreID)
        copy.enqueue { [weak self] in
            for task in earlier { await task.value }
            await self?.readDeviceCatalog(for: copy)
        }
    }

    /// Refuses sign-out while the device catalog's copy into `userID`'s account may still need
    /// this device. Call before leaving deletes the account's catalog.
    ///
    /// With a copy open, waits for its steps under way, then throws
    /// ``AccountSession/LeaveError/unsyncedChanges`` while the account's store still sends or
    /// uploads something the copy gave it. A copy that cannot settle with nothing under way, as
    /// when the server refuses a copied row, is reported and does not refuse: the device catalog
    /// keeps those rows and stays bound, and refusing would hold the person in with nothing they
    /// can do.
    ///
    /// With no copy open, the catalog on disk decides:
    /// - A copy that settled, whose delete of the catalog then failed, does not refuse. The failed
    ///   delete was reported, and the catalog's next open deletes it instead.
    /// - A catalog still bound to `userID` that no copy opened throws
    ///   ``AccountSession/LeaveError/deviceCatalogUnreadable`` once the sign-in is confirmed, since
    ///   the catalog could not be opened, and ``AccountSession/LeaveError/unsyncedChanges`` before.
    /// - A binding that cannot be read is reported and does not refuse.
    func refuseUnsettledDeviceCopy(into userID: String) async throws {
        guard let copy = deviceCopy, copy.accountUserID == userID else {
            guard deviceCatalogExists else { return }
            let state: DeviceCatalog.CopyState
            do {
                state = try await Self.deviceCatalogCopyState(root: storeRoot)
            } catch {
                // Leaving costs at most a second copy later; refusing would hold the person in.
                diagnostics.report(error, area: .account)
                return
            }
            guard state.boundUser == userID, !state.isSettled else { return }
            // A confirmed sign-in opens a copy, so none is open only for a catalog it could not open.
            guard case .signedIn(userID, confirmed: true) = phase else { throw LeaveError.unsyncedChanges }
            throw LeaveError.deviceCatalogUnreadable
        }
        await copy.work?.value
        guard deviceCopy === copy, copy.isBound, let device = copy.device, let account = store,
            account.userID == userID
        else { return }
        let progress = try await CatalogCopy.progress(device: device, account: account)
        if progress.hasWorkUnderWay { throw LeaveError.unsyncedChanges }
        if !progress.isSettled {
            diagnostics.report(CatalogCopy.NotSettled(accountUserID: userID), area: .account)
        }
    }

    /// Ends the copy once its account is no longer the one signed in, as after Cancel sign-in or
    /// a sign-out. The device catalog stays as the copy left it.
    func endDeviceCopyUnlessSignedIn() {
        guard let deviceCopy else { return }
        if case .signedIn(deviceCopy.accountUserID, _) = phase { return }
        endDeviceCopy()
    }

    /// Call after each sync of `synced` lands. The first one is the account's first full pull,
    /// which the choice and the copy wait for, so the account's own settings win. Each later one
    /// may have settled the copy.
    func deviceCopySynced(_ synced: CrosstuneStore) {
        guard let copy = deviceCopy, synced.userID == copy.accountUserID else { return }
        copy.enqueue { [weak self] in await self?.advance(copy, account: synced) }
    }

    /// Ends the open copy, or only `expected` while it is the open one, and closes its catalog
    /// through the catalog's close work.
    func endDeviceCopy(_ expected: DeviceCopy? = nil) {
        guard let copy = deviceCopy, expected.map({ $0 === copy }) ?? true else { return }
        deviceCopy = nil
        deviceSignIn = nil
        closeDeviceCatalog(of: copy)
    }

    private func readDeviceCatalog(for copy: DeviceCopy) async {
        guard deviceCopy === copy else { return }
        if await Self.deleteSettledDeviceCatalog(root: storeRoot, diagnostics: diagnostics) {
            guard deviceCopy === copy else { return }
            endDeviceCopy(copy)
            await deviceCatalogDeleted(into: copy.accountUserID)
            return
        }
        let device: CrosstuneStore
        do {
            device = try await openDeviceCatalog().get()
        } catch {
            // A catalog a newer build wrote stays for that build, and the account opens as today.
            if !(error is CrosstuneStore.WrittenByNewerBuild) { diagnostics.report(error, area: .account) }
            endDeviceCopy(copy)
            return
        }
        // Before the copy reads it, so a capture a crash cut short is finished, not left capturing.
        await storeOpened(device)
        let bound: String?
        do {
            bound = try await device.meta(.deviceCatalogBoundUser, as: String.self)
        } catch {
            diagnostics.report(error, area: .account)
            try? device.close()
            endDeviceCopy(copy)
            return
        }
        guard deviceCopy === copy, bound == nil || bound == copy.accountUserID else {
            // A copy into another account continues only on that account's sign-in.
            try? device.close()
            endDeviceCopy(copy)
            return
        }
        copy.device = device
        copy.isBound = bound != nil
        // A copy that started continues without asking, beside an account the person already uses.
        deviceSignIn = copy.isBound ? nil : .pulling
        stopWaitingForFirstPullIfBlocked()
    }

    /// Stops waiting for the account's first pull while the app needs an update, the person must
    /// sign in again, or the account's catalog did not open, none of which lets a pull land. The
    /// account's catalog then shows with that prompt or failure. The device catalog stays unbound
    /// and as it was, so the next sign-in asks again. Call whenever one of these turns true.
    func stopWaitingForFirstPullIfBlocked() {
        guard deviceSignIn == .pulling || deviceSignIn == .opening,
            updateRequired || needsSignIn || storeFailure != nil
        else { return }
        deviceSignIn = nil
    }

    private func advance(_ copy: DeviceCopy, account: CrosstuneStore) async {
        guard deviceCopy === copy, !copy.isCancelling, let device = copy.device, store === account else { return }
        do {
            if copy.hasCopied {
                try await finishIfSettled(copy, device: device, account: account)
                return
            }
            if !copy.isBound {
                // Already asked, and waiting for the person.
                guard deviceSignIn == .pulling else { return }
                async let deviceRead = device.contentCounts()
                async let accountRead = account.contentCounts()
                let (deviceCounts, accountCounts) = try await (deviceRead, accountRead)
                guard deviceCopy === copy, !copy.isCancelling else { return }
                if !deviceCounts.isEmpty, !accountCounts.isEmpty {
                    deviceSignIn = .choosing(device: deviceCounts, account: accountCounts)
                    return
                }
            }
            await runCopy(copy, device: device, account: account)
        } catch {
            diagnostics.report(error, area: .account)
        }
    }

    private func runCopy(_ copy: DeviceCopy, device: CrosstuneStore, account: CrosstuneStore) async {
        let bought = await boughtWithoutAccount(in: device)
        guard deviceCopy === copy, !copy.isCancelling else { return }
        if !copy.isBound { deviceSignIn = .copying }
        // The copy binds the catalog first, so a failure past this point is retried without asking.
        copy.isBound = true
        let copied: Bool
        do {
            try await CatalogCopy.copy(from: device, into: account, accountUserID: copy.accountUserID)
            copied = true
        } catch {
            // The device catalog keeps everything, and the next sync tries again.
            diagnostics.report(error, area: .account)
            copied = false
        }
        guard deviceCopy === copy else { return }
        if deviceSignIn != nil { deviceSignIn = .done }
        guard copied else { return }
        copy.hasCopied = true
        // What is left behind moves again before the device catalog goes.
        if let moveDeviceSharedItems { _ = await moveDeviceSharedItems(copy.accountUserID) }
        if bought { await restoreDevicePurchase(clearingIn: device) }
        // Its landing checks whether the copy settled.
        if store === account { await syncNow() }
    }

    private func finishIfSettled(_ copy: DeviceCopy, device: CrosstuneStore, account: CrosstuneStore) async throws {
        guard try await CatalogCopy.isSettled(device: device, account: account), deviceCopy === copy else { return }
        endDeviceCopy(copy)
        // The finish closes it, so nothing else that holds the copy writes through it or closes it.
        copy.device = nil
        do {
            try await CatalogCopy.finish(device: device, account: account, root: storeRoot)
        } catch {
            try? device.close()
            // Otherwise the catalog's next open deletes it once the finish marked it settled, and
            // continues the copy when the finish failed before that.
            if !deviceCatalogExists { await deviceCatalogDeleted(into: copy.accountUserID) }
            throw error
        }
        await deviceCatalogDeleted(into: copy.accountUserID)
    }

    /// Call once the device catalog is gone into `userID`'s account. Its shared items go too, but
    /// only once none is left behind.
    private func deviceCatalogDeleted(into userID: String) async {
        forgetStartedWithoutAccount()
        await moveLeftoverSharedItems(into: userID)
    }

    /// Whether this device bought or restored Premium without an account. A catalog that cannot
    /// say counts as no purchase, and the failure is reported.
    private func boughtWithoutAccount(in device: CrosstuneStore) async -> Bool {
        do {
            return try await device.meta(.boughtWithoutAccount, as: Bool.self) ?? false
        } catch {
            diagnostics.report(error, area: .account)
            return false
        }
    }

    /// Restores the purchase made without an account into the signed-in account, once the purchase
    /// client holds it, then asks the server to look again. Once the store answered, clears the
    /// mark in `device`, if it is still there, so a later run of the copy does not restore again.
    private func restoreDevicePurchase(clearingIn device: CrosstuneStore?) async {
        guard let restorePurchases else { return }
        await purchasesIdentified()
        guard await restorePurchases() else { return }
        if let device {
            do {
                try await device.setMeta(.boughtWithoutAccount, to: false)
            } catch {
                diagnostics.report(error, area: .account)
            }
        }
        do {
            try await syncEngine?.refreshBilling()
        } catch {
            // The store's webhook grants Premium either way, and the next sync brings it.
            logger.notice("The billing refresh after a restore failed: \(error, privacy: .private)")
        }
    }
}
