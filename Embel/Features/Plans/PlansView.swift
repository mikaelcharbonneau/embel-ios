import StoreKit
import SwiftUI

/// Plans, as on the website's /plans page: Free, Pro and Studio with their credits and people, the
/// workspace's current plan and credits, and buying through Apple's In-App Purchase (docs/apple-billing.md
/// on the website). Only the workspace's owner buys; a workspace that pays on the website changes its
/// plan there, and one that pays through Apple changes it in Apple's subscription settings.
struct PlansView: View {
    let shell: ShellModel
    @Environment(AppModel.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var billing: BillingSummary?
    @State private var workspace: WorkspaceSummary?
    @State private var loadFailed = false
    @State private var buying: String?
    @State private var restoring = false
    @State private var problem: String?
    @State private var notice: String?
    @State private var managing = false

    private static let order = ["free", "pro", "studio"]
    private static let descriptions = [
        "free": "Try the full branding journey.",
        "pro": "For building a brand from idea to assets.",
        "studio": "For people working on several brands.",
    ]
    private static let fallbackCredits = ["free": 30, "pro": 150, "studio": 500]
    private static let fallbackPeople = ["free": 1, "pro": 3, "studio": 10]

    private var purchases: Purchases { app.purchases }
    private var isOwner: Bool { workspace?.isOwner == true }
    private var store: String? { billing?.store }
    /// The plan is paid on the website (Stripe) or in the Android app (Google Play): it can't be bought or
    /// changed here, and Apple would charge for a purchase the server then refuses.
    private var paysElsewhere: Bool { store == "stripe" || store == "google" }
    private var current: String { billing?.currentPlanId ?? "free" }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                if let workspace {
                    (Text("For ") + Text(workspace.name).bold())
                        .font(.embelBody)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
                if let problem { EmbelErrorMessage(text: problem) }
                if let notice {
                    Text(notice)
                        .font(.embelBody)
                        .foregroundStyle(Tokens.Palette.text)
                        .padding(Tokens.Space.s4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(
                            RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                                .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
                        )
                }
                if loadFailed, billing == nil {
                    EmbelErrorMessage(text: "This workspace’s plan can’t be shown right now. Check your connection and try again.")
                    Button("Try again") { Task { await load() } }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
                        .fixedSize()
                } else if let billing {
                    currentPlan(billing)
                    statusNotes(billing)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 240), spacing: Tokens.Space.s4, alignment: .top)],
                        alignment: .leading,
                        spacing: Tokens.Space.s4
                    ) {
                        ForEach(Self.order, id: \.self) { plan in card(plan, billing: billing) }
                    }
                    footer
                } else {
                    ProgressView("Loading plans…")
                }
            }
            .frame(maxWidth: 960, alignment: .leading)
            .padding(Tokens.Space.s4)
            .frame(maxWidth: .infinity)
        }
        .background(Tokens.Palette.bgCanvas)
        .navigationTitle("Plans")
        .task { await load() }
        #if os(macOS)
        // A Mac has no in-app subscriptions sheet: the App Store's own page opens instead, and the
        // plan is read again when the person comes back to Embel.
        .onChange(of: managing) {
            guard managing else { return }
            managing = false
            if let url = URL(string: "https://apps.apple.com/account/subscriptions") { openURL(url) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if billing?.store == "apple" { Task { await refresh() } }
        }
        #else
        .manageSubscriptionsSheet(isPresented: $managing)
        .onChange(of: managing) { if !managing { Task { await refresh() } } }
        #endif
        .onChange(of: purchases.lastRecorded?.periodEnd) {
            if let recorded = purchases.lastRecorded { billing = recorded }
        }
    }

    // MARK: Parts

    private func currentPlan(_ billing: BillingSummary) -> some View {
        let monthly = billing.workspace?.monthlyCredits
        let left = max(0, billing.balance)
        return VStack(alignment: .leading, spacing: Tokens.Space.s1) {
            Text("\(billing.planName) plan")
                .font(.embelTitleMedium)
                .foregroundStyle(Tokens.Palette.text)
            Text(monthly.map { "\(left) of \(Wording.counted($0, "credit", "credits")) left" } ?? "\(Wording.counted(left, "credit", "credits")) left")
                .font(.embelBody)
                .foregroundStyle(Tokens.Palette.text)
            Text(renewal(billing))
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
        }
    }

    @ViewBuilder private func statusNotes(_ billing: BillingSummary) -> some View {
        if !isOwner {
            SettingsNote(text: "Only the workspace owner can change the plan.")
        } else if store == "stripe" {
            SettingsNote(text: "This workspace pays for its plan on the Embel website. Change or cancel it there.")
        } else if store == "google" {
            SettingsNote(text: "This workspace pays for its plan through Google Play. Change or cancel it in the Google Play Store app on the Android device that bought it.")
        }
        if billing.subscription?.status == "past_due" {
            SettingsNote(
                text: store == "apple"
                    ? "The last payment through Apple didn’t go through. Apple is trying again; updating the payment method in the Apple account that pays keeps the plan."
                    : store == "google"
                    ? "The last payment through Google Play didn’t go through. Google is trying again; updating the payment method in Google Play keeps the plan."
                    : "The last payment for this workspace didn’t go through. The workspace owner can update the payment method on the Embel website to keep the plan.",
                danger: true
            )
        }
        if purchases.productsFailed, isOwner, !paysElsewhere {
            SettingsNote(text: "Plans can’t be bought from the App Store right now. Try again later.", danger: true)
        }
    }

    private func card(_ plan: String, billing: BillingSummary) -> some View {
        let info = billing.plans?.first(where: { $0.id == plan })
        let name = info?.name ?? plan.prefix(1).uppercased() + plan.dropFirst()
        let credits = info?.monthlyCredits ?? Self.fallbackCredits[plan] ?? 0
        let people = info?.maxMembers ?? Self.fallbackPeople[plan] ?? 1
        let isCurrent = plan == current
        let shape = RoundedRectangle(cornerRadius: Tokens.Radius.card, style: .continuous)
        return VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.embelTitleSmall).foregroundStyle(Tokens.Palette.text)
                Spacer(minLength: Tokens.Space.s2)
                if isCurrent {
                    Text("Current plan")
                        .font(.embelCaption)
                        .foregroundStyle(Tokens.Palette.text)
                        .padding(.horizontal, Tokens.Space.s2)
                        .padding(.vertical, 2)
                        .background(Tokens.Palette.bgSelected, in: RoundedRectangle(cornerRadius: Tokens.Radius.inset))
                }
            }
            Text(price(plan))
                .font(.embelTitleLarge)
                .foregroundStyle(Tokens.Palette.text)
            Text(Self.descriptions[plan] ?? "")
                .font(.embelSmall)
                .foregroundStyle(Tokens.Palette.textMuted)
            VStack(alignment: .leading, spacing: Tokens.Space.s1) {
                Label("\(credits) credits each month", systemImage: "checkmark")
                Label(people == 1 ? "1 person" : "Up to \(people) people", systemImage: "checkmark")
            }
            .font(.embelSmall)
            .foregroundStyle(Tokens.Palette.text)
            action(plan, name: name, billing: billing)
        }
        .padding(Tokens.Space.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tokens.Palette.bgPaper, in: shape)
        .overlay(shape.strokeBorder(isCurrent ? Tokens.Palette.borderSelected : Tokens.Palette.border, lineWidth: Tokens.Size.border))
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func action(_ plan: String, name: String, billing: BillingSummary) -> some View {
        let subscription = billing.subscription
        if plan == "free" {
            if subscription != nil {
                SettingsNote(text: subscription?.cancelAtPeriodEnd == true
                    ? "This workspace returns to Free when the month paid for ends."
                    : "If \(billing.planName) is cancelled, this workspace returns to Free when the month paid for ends.")
            }
        } else if let pending = subscription?.pendingPlanId, pending == plan {
            SettingsNote(text: "Starts on \(SettingsDates.renewalDay(subscription?.currentPeriodEnd ?? billing.periodEnd)).")
        } else if !isOwner || paysElsewhere {
            EmptyView()
        } else if store == "apple" && plan == current {
            Button("Manage subscription") { managing = true }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
        } else if let product = purchases.products[plan] {
            Button {
                Task { await buy(product, plan: plan) }
            } label: {
                if buying == plan {
                    ProgressView().tint(plan == "pro" && store == nil ? Tokens.Palette.onAccent : Tokens.Palette.text)
                } else {
                    Text(store == "apple" ? "Switch to \(name)" : "Upgrade to \(name)")
                }
            }
            .buttonStyle(EmbelButtonStyle(variant: plan == "pro" && store == nil ? .primary : .secondary))
            .disabled(buying != nil || restoring || !purchases.unrecorded.isEmpty)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            if isOwner, !paysElsewhere {
                Button {
                    Task { await restore() }
                } label: {
                    BusyLabel(busy: restoring) { Text("Restore purchases") }
                }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                .disabled(buying != nil || restoring)
                .fixedSize()
            }
            SettingsNote(text: "Payment is charged to your Apple account. The subscription renews each month unless it’s cancelled at least 24 hours before the end of the period. Manage or cancel it in your Apple account settings. Credits don’t carry over to the next month.")
            HStack(spacing: Tokens.Space.s4) {
                link("Terms of Use", "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")
                link("Embel terms", "https://www.embel.xyz/terms")
                link("Privacy", "https://www.embel.xyz/privacy")
            }
        }
        .padding(.top, Tokens.Space.s2)
    }

    private func link(_ title: String, _ address: String) -> some View {
        Button(title) { if let url = URL(string: address) { openURL(url) } }
            .font(.embelSmall)
            .foregroundStyle(Tokens.Palette.text)
            .underline()
            .buttonStyle(.plain)
    }

    // MARK: Words

    private func price(_ plan: String) -> String {
        if plan == "free" { return "$0 a month" }
        if let product = purchases.products[plan] { return "\(product.displayPrice) a month" }
        return plan == "pro" ? "$7.99 a month" : "$27.99 a month"
    }

    private func renewal(_ billing: BillingSummary) -> String {
        let date = SettingsDates.renewalDay(billing.subscription?.currentPeriodEnd ?? billing.periodEnd)
        guard let subscription = billing.subscription else { return "New credits arrive on \(date)." }
        if subscription.cancelAtPeriodEnd { return "The plan ends on \(date). The workspace returns to Free after that." }
        if let pending = subscription.pendingPlanId {
            let next = billing.plans?.first(where: { $0.id == pending })
            let name = next?.name ?? pending.capitalized
            let credits = next?.monthlyCredits ?? Self.fallbackCredits[pending] ?? 0
            return "Your plan changes to \(name) on \(date), with \(credits) new credits."
        }
        return "The plan renews on \(date)."
    }

    // MARK: Actions

    private func load() async {
        #if DEBUG
        if ShellModel.debugSample {
            // Debug builds only: no account, so a made-up Free workspace, as on the other screens.
            workspace = WorkspaceSummary(id: ShellModel.sampleWorkspaceId, name: "Sample workspace", role: "owner", first: true, memberCount: 1)
            billing = BillingSummary(
                planId: "free", balance: 30, periodEnd: "2026-12-31T00:00:00Z", subscription: nil,
                workspace: nil, plans: nil, store: nil)
            await purchases.loadProducts()
            return
        }
        #endif
        guard let api = app.backend?.webAPI else { return }
        async let products: Void = purchases.loadProducts()
        do {
            async let list = api.workspaces()
            async let summary = api.billing()
            let (loadedList, loadedBilling) = try await (list, summary)
            workspace = loadedList.current
            billing = loadedBilling
            loadFailed = false
        } catch is CancellationError {
        } catch {
            loadFailed = true
        }
        await products
    }

    private func refresh() async {
        guard let api = app.backend?.webAPI else { return }
        do {
            billing = try await api.billing()
        } catch is CancellationError {
            return
        } catch {
            // The plan on screen may be out of date; say so rather than show it as current.
            problem = "Your plan couldn’t be refreshed. Check your connection, then open Plans again."
            return
        }
        await shell.reload(using: app.backend)
    }

    private func buy(_ product: Product, plan: String) async {
        guard let workspace else { return }
        buying = plan
        problem = nil
        notice = nil
        defer { buying = nil }
        do {
            switch try await purchases.buy(product, workspaceId: workspace.id) {
            case .recorded(let updated):
                billing = updated
                notice = "Thank you. This workspace’s \(updated.planName) plan is active."
                Haptics.play(.success)
                await shell.reload(using: app.backend)
            case .pending:
                notice = "Waiting for approval. Your plan starts once it’s approved."
            case .cancelled:
                break
            }
        } catch let failure as AppleTransactionFailure {
            problem = failure.message
            Haptics.play(.failure)
        } catch Purchases.PurchaseError.unverified {
            // Apple reported a purchase the app could not verify: whether it was charged is not known here.
            problem = "Apple’s confirmation of this purchase couldn’t be verified, so your plan wasn’t changed. If you were charged, \(Platform.tap) Restore purchases."
            Haptics.play(.failure)
        } catch {
            problem = "The purchase didn’t go through. Nothing was charged. Try again."
            Haptics.play(.failure)
        }
    }

    private func restore() async {
        guard let workspace else { return }
        restoring = true
        problem = nil
        notice = nil
        defer { restoring = false }
        do {
            if let updated = try await purchases.restore(workspaceId: workspace.id) {
                await refresh()
                if updated.store == "apple" { notice = "Your purchases are restored." }
            } else {
                notice = "This Apple ID has no Embel plan to restore."
            }
        } catch let failure as AppleTransactionFailure {
            problem = failure.message
        } catch {
            problem = "Purchases couldn’t be restored. Check your connection and try again."
        }
    }
}
