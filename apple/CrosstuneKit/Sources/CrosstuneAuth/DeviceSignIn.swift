import CrosstuneStore
import Foundation
import os

private let logger = Logger(subsystem: "app.crosstune.Crosstune", category: "device-sign-in")

/// Where a sign-in from the device catalog stands: a person who used the app without an account
/// signed in, and the device's tunes are on their way into the account.
public enum DeviceSignInStep: Equatable, Sendable {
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
        case .pulling, .choosing: true
        case .copying, .done: false
        }
    }
}

/// The copy of the device catalog into one account: the device catalog's own store, opened beside
/// the account's, and the steps that run on it one at a time.
@MainActor
final class DeviceCopy {
    let accountUserID: String
    /// Nil until it opens.
    var device: CrosstuneStore?
    /// Whether the device catalog belongs to this account's copy, so the copy runs without asking.
    var isBound = false
    /// Whether a copy ran in this session, so each sync after it checks whether the copy settled.
    var hasCopied = false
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
        guard case .choosing = deviceSignIn, let copy = deviceCopy else { return }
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
        guard case .choosing = deviceSignIn, let copy = deviceCopy else { return }
        deviceSignIn = .done
        await copy.work?.value
        guard deviceCopy === copy, let device = copy.device else { return }
        deviceCopy = nil
        let bought = await boughtWithoutAccount(in: device)
        do {
            try device.close()
            try CrosstuneStore.delete(userID: CrosstuneStore.deviceStoreID, root: storeRoot)
            startedWithoutAccount = false
            userLeft?(CrosstuneStore.deviceStoreID)
        } catch {
            // The device catalog stays, unbound, so the next sign-in asks again.
            diagnostics.report(error, area: .account)
        }
        if bought { await restoreDevicePurchase(clearingIn: nil) }
    }

    /// Signs out of the account, deletes its catalog on this device, and returns to the device
    /// catalog as it was. Call when the person chose Cancel sign-in, before any choice.
    ///
    /// - Throws: A ``AccountSession/LeaveError`` when the account's catalog on this device holds
    ///   work the server does not have, as an edit made offline before the sign-in was confirmed,
    ///   and Clerk's error when it could not end the session. Either way nothing changed.
    public func cancelSignIn() async throws {
        guard case .signedIn(let userID, confirmed: true) = phase, let copy = deviceCopy,
            copy.accountUserID == userID, !copy.isBound, deviceSignIn?.isBeforeChoice == true
        else { return }
        // The folder goes with the session, so nothing may be in it that only this device holds.
        if let account = store, account.userID == userID { try await Self.refuseUnsent(in: account) }
        let wasStartedWithoutAccount = startedWithoutAccount
        // Before the session ends, so the app goes straight back to the device catalog, never
        // through the welcome screen.
        startedWithoutAccount = true
        do {
            try await services.account.signOut()
        } catch {
            // Clerk can sign out on this device even when its request fails.
            guard services.account.isLoaded, services.account.user?.id != userID else {
                startedWithoutAccount = wasStartedWithoutAccount
                throw error
            }
        }
        clerkUserChanged()
        phaseChanged()
        await closing[userID]?.value
        await opens[userID]?.task.value
        // The same account signed in again meanwhile, and its catalog is open again.
        if case .signedIn(userID, _) = phase { return }
        try CrosstuneStore.delete(userID: userID, root: storeRoot)
        userLeft?(userID)
    }

    /// Starts the copy of the device catalog into `userID`'s account, whose sign-in is confirmed,
    /// when the device holds a catalog. One bound to another account is left alone.
    func startDeviceCopy(into userID: String) {
        if deviceCopy?.accountUserID == userID { return }
        endDeviceCopy()
        guard DeviceCatalog.exists(root: storeRoot) else { return }
        let copy = DeviceCopy(accountUserID: userID)
        deviceCopy = copy
        deviceSignIn = .pulling
        let deviceID = CrosstuneStore.deviceStoreID
        // The device catalog's own store may still be closing from the device phase.
        let earlier = [closing[deviceID], opens[deviceID]?.task].compactMap(\.self)
        copy.enqueue { [weak self] in
            for task in earlier { await task.value }
            await self?.openDeviceCatalog(for: copy)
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

    private func endDeviceCopy() {
        guard let copy = deviceCopy else { return }
        deviceCopy = nil
        deviceSignIn = nil
        let deviceID = CrosstuneStore.deviceStoreID
        let previous = closing[deviceID]
        let work = copy.work
        // Registered as closing, so the device phase opens the catalog only once this has let go.
        closing[deviceID] = Task { [weak self] in
            await previous?.value
            await work?.value
            try? copy.device?.close()
            self?.closing[deviceID] = nil
        }
    }

    private func openDeviceCatalog(for copy: DeviceCopy) async {
        guard deviceCopy === copy else { return }
        let opened = await Self.openStore(
            userID: CrosstuneStore.deviceStoreID, root: storeRoot, diagnostics: diagnostics)
        let device: CrosstuneStore
        do {
            device = try opened.get()
        } catch {
            // A catalog a newer build wrote stays for that build, and the account opens as today.
            if !(error is DeviceCatalog.WrittenByNewerBuild) { diagnostics.report(error, area: .account) }
            dropDeviceCopy(copy)
            return
        }
        let bound: String?
        do {
            bound = try await device.meta(.deviceCatalogBoundUser, as: String.self)
        } catch {
            diagnostics.report(error, area: .account)
            try? device.close()
            dropDeviceCopy(copy)
            return
        }
        guard deviceCopy === copy, bound == nil || bound == copy.accountUserID else {
            // A copy into another account continues only on that account's sign-in.
            try? device.close()
            dropDeviceCopy(copy)
            return
        }
        copy.device = device
        copy.isBound = bound != nil
        // A copy that started continues without asking, beside an account the person already uses.
        if copy.isBound { deviceSignIn = nil }
    }

    private func dropDeviceCopy(_ copy: DeviceCopy) {
        guard deviceCopy === copy else { return }
        deviceCopy = nil
        deviceSignIn = nil
    }

    private func advance(_ copy: DeviceCopy, account: CrosstuneStore) async {
        guard deviceCopy === copy, let device = copy.device, store === account else { return }
        do {
            if copy.hasCopied {
                try await finishIfSettled(copy, device: device, account: account)
                return
            }
            if !copy.isBound {
                // Already asked, and waiting for the person.
                guard deviceSignIn == .pulling else { return }
                let deviceCounts = try await device.contentCounts()
                let accountCounts = try await account.contentCounts()
                guard deviceCopy === copy else { return }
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
        if !copy.isBound { deviceSignIn = .copying }
        // The copy binds the catalog first, so a failure past this point is retried without asking.
        copy.isBound = true
        let bought = await boughtWithoutAccount(in: device)
        do {
            try await CatalogCopy.copy(from: device, into: account, accountUserID: copy.accountUserID)
        } catch {
            // The device catalog keeps everything, and the next sync tries again.
            diagnostics.report(error, area: .account)
            if deviceSignIn != nil { deviceSignIn = .done }
            return
        }
        guard deviceCopy === copy else { return }
        copy.hasCopied = true
        if deviceSignIn != nil { deviceSignIn = .done }
        deviceCatalogCopied?(copy.accountUserID)
        if bought { await restoreDevicePurchase(clearingIn: device) }
        // Its landing checks whether the copy settled.
        if store === account { await sync?.sync() }
    }

    private func finishIfSettled(_ copy: DeviceCopy, device: CrosstuneStore, account: CrosstuneStore) async throws {
        guard try await CatalogCopy.isSettled(device: device, account: account), deviceCopy === copy else { return }
        deviceCopy = nil
        deviceSignIn = nil
        do {
            try await Self.finishCopy(device: device, account: account, root: storeRoot)
        } catch {
            // The catalog stays bound to this account, and the next launch continues the copy.
            try? device.close()
            throw error
        }
        // The next launch opens the account rather than an empty device catalog.
        startedWithoutAccount = false
        userLeft?(CrosstuneStore.deviceStoreID)
    }

    /// Runs off the main actor, where the start without an account cannot be forgotten, so the
    /// caller forgets it once this returns.
    nonisolated private static func finishCopy(device: CrosstuneStore, account: CrosstuneStore, root: URL) async throws
    {
        try await CatalogCopy.finish(device: device, account: account, root: root) {}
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

    /// Restores the purchase made without an account into the signed-in account, then asks the
    /// server to look again. Once the store answered, clears the mark in `device`, if it is still
    /// there, so a later run of the copy does not restore again.
    private func restoreDevicePurchase(clearingIn device: CrosstuneStore?) async {
        guard let restorePurchases, await restorePurchases() else { return }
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
