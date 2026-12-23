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
    @State private var model = PlansModel()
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
    private var api: EmbelWebAPI? { app.backend?.webAPI }
    private var store: String? { model.billing?.store }
    /// The plan is paid through Apple, or none is: what Apple says about payments applies.
    private var paysHere: Bool { store == nil || store == "apple" }
    private var current: String { model.billing?.currentPlanId ?? "free" }

    var body: some View {
        ScrollViewReader { page in
            plans
                // What came of a button further down is said at the top.
                .onChange(of: model.message) { _, message in
                    guard let message else { return }
                    withAnimation { page.scrollTo(Self.top, anchor: .top) }
                    // Over the name of the button that takes the pressed one's place.
                    var spoken = AttributedString(message.text)
                    spoken.accessibilitySpeechAnnouncementPriority = .high
                    AccessibilityNotification.Announcement(spoken).post()
                }
        }
    }

    private static let top = "top"

    private var plans: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Tokens.Space.s6) {
                if let workspace = model.workspace {
                    (Text("For ") + Text(workspace.name).bold())
                        .font(.embelBody)
                        .foregroundStyle(Tokens.Palette.textMuted)
                }
                switch model.message {
                case .problem(let text): EmbelErrorMessage(text: text)
                case .notice(let text):
                    Text(text)
                        .font(.embelBody)
                        .foregroundStyle(Tokens.Palette.text)
                        .padding(Tokens.Space.s4)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(
                            RoundedRectangle(cornerRadius: Tokens.Radius.control, style: .continuous)
                                .strokeBorder(Tokens.Palette.border, lineWidth: Tokens.Size.border)
                        )
                case nil: EmptyView()
                }
                if model.loadFailed, model.billing == nil {
                    EmbelErrorMessage(text: "This workspace’s plan can’t be shown right now. Check your connection and try again.")
                    Button("Try again") { Task { await load() } }
                        .buttonStyle(EmbelButtonStyle(variant: .secondary))
                        .fixedSize()
                } else if let billing = model.billing {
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
            .id(Self.top)
        }
        .background(Tokens.Palette.bgCanvas)
        .navigationTitle("Plans")
        // Read again on every visit: the plan may have been bought or changed on the website meanwhile.
        .visitTask { await load() }
        .onLeaving { model.close() }
        #if os(macOS)
        // A Mac has no in-app subscriptions sheet: the App Store's own page opens instead. The plan is
        // read again when the person comes back to Embel, from there or from the website.
        .onChange(of: managing) {
            guard managing else { return }
            managing = false
            if let url = URL(string: "https://apps.apple.com/account/subscriptions") { openURL(url) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await refresh() }
        }
        #else
        .manageSubscriptionsSheet(isPresented: $managing)
        .onChange(of: managing) { if !managing { Task { await refresh() } } }
        #endif
        .onChange(of: purchases.recordings) { Task { await load() } }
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
            if let renewal = renewal(billing) {
                Text(renewal)
                    .font(.embelSmall)
                    .foregroundStyle(Tokens.Palette.textMuted)
            }
        }
    }

    @ViewBuilder private func statusNotes(_ billing: BillingSummary) -> some View {
        if let note = model.obstacleNote { SettingsNote(text: note) }
        if model.paysForNothing, model.message?.text.contains(AppleTransactionFailure.refunds) != true {
            SettingsNote(text: PlansModel.paysForNothingNote, danger: true)
        }
        if !purchases.unrecorded.isEmpty, model.message == nil, model.obstacle != .notAddedYet {
            SettingsNote(
                text: "Apple confirmed a purchase that Embel hasn’t recorded yet. It tries again each time you open Plans.",
                danger: true
            )
        }
        if model.overdue {
            SettingsNote(
                text: store == "apple"
                    ? "The last payment through Apple didn’t go through. Apple is trying again; updating the payment method in the Apple account that pays keeps the plan."
                    : store == "google"
                    ? "The last payment through Google Play didn’t go through. Google is trying again; updating the payment method in Google Play keeps the plan."
                    : "The last payment for this workspace didn’t go through. The workspace owner can update the payment method on the Embel website to keep the plan.",
                danger: true
            )
        }
        if purchases.productsFailed, model.isOwner, paysHere {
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
                Label(
                    plan == "free" && billing.workspace?.freeAllowance == false
                        ? "No monthly credits in this workspace" : "\(credits) credits each month",
                    systemImage: "checkmark"
                )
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
                SettingsNote(text: model.ending
                    ? "This workspace returns to Free when the month paid for ends."
                    : "If \(billing.planName) is cancelled, this workspace returns to Free when the month paid for ends.")
            }
        } else if plan == model.nextPlan {
            // Apple's month is over by then. Stripe has moved on to the next one, so its day is still ahead.
            SettingsNote(text: model.overdue && store == "apple"
                ? "Starts once the last payment goes through."
                : "Starts on \(SettingsDates.renewalDay(subscription?.currentPeriodEnd ?? billing.periodEnd)).")
        } else if store == "apple", plan == current, model.obstacle == nil || model.paysAsMember {
            Button("Manage subscription") {
                model.clearMessage()
                managing = true
            }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
        } else if model.sells(plan), purchases.products[plan] != nil {
            Button {
                Task { await buy(plan) }
            } label: {
                if model.buying == plan {
                    ProgressView().tint(plan == "pro" && store == nil ? Tokens.Palette.onAccent : Tokens.Palette.text)
                } else {
                    Text(store == "apple" ? "Switch to \(name)" : "Upgrade to \(name)")
                }
            }
            .buttonStyle(EmbelButtonStyle(variant: plan == "pro" && store == nil ? .primary : .secondary))
            .disabled(model.busy || !purchases.unrecorded.isEmpty)
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: Tokens.Space.s3) {
            if model.isOwner, paysHere {
                Button {
                    Task { await restore() }
                } label: {
                    BusyLabel(busy: model.restoring) { Text("Restore purchases") }
                }
                .buttonStyle(EmbelButtonStyle(variant: .secondary))
                .disabled(model.busy)
                .fixedSize()
                SettingsNote(text: "Payment is charged to your Apple account. The subscription renews each month unless it’s cancelled at least 24 hours before the end of the period. Manage or cancel it in your Apple account settings.")
            }
            SettingsNote(text: "Credits don’t carry over to the next month.")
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

    /// What happens when the month ends. Nothing while a payment is failing, which has its own note.
    private func renewal(_ billing: BillingSummary) -> String? {
        let date = SettingsDates.renewalDay(billing.subscription?.currentPeriodEnd ?? billing.periodEnd)
        guard let subscription = billing.subscription else {
            return billing.workspace?.monthlyCredits == 0
                ? "No new credits arrive on Free. Free monthly credits go to each person’s first workspace only."
                : "New credits arrive on \(date)."
        }
        if model.overdue { return nil }
        if model.ending { return "The plan ends on \(date). The workspace returns to Free after that." }
        if let pending = model.nextPlan {
            let next = billing.plans?.first(where: { $0.id == pending })
            let name = next?.name ?? pending.capitalized
            let credits = next?.monthlyCredits ?? Self.fallbackCredits[pending] ?? 0
            return "Your plan changes to \(name) on \(date), with \(credits) new credits."
        }
        return "The plan renews on \(date)."
    }

    // MARK: Actions

    private func load(staying: Bool = false) async {
        #if DEBUG
        if ShellModel.debugSample {
            model.loadSample()
            await purchases.loadProducts()
            return
        }
        #endif
        async let products: Void = purchases.loadProducts()
        await model.load(using: api, from: purchases, staying: staying)
        // The sidebar and the Menu show the plan and the credits too.
        if let billing = model.billing, let shown = shell.credits,
           shown.planId != billing.currentPlanId || shown.balance != billing.balance {
            // Its own task: closing Plans meanwhile would leave the credits unread, and their line gone.
            await Task { await shell.reload(using: app.backend) }.value
        }
        await products
        if !model.busy { await purchases.sendUnrecorded() }
    }

    /// The same, with the rest of the app, when the plan or credits may have changed here.
    private func refresh(staying: Bool = false) async {
        await load(staying: staying)
        await shell.reload(using: app.backend)
    }

    private func buy(_ plan: String) async {
        let bought = await model.buy(plan, using: api, from: purchases)
        if bought { Haptics.play(.success) } else if case .problem = model.message { Haptics.play(.failure) }
        // What stood in the way is new here, too. Only changing one's mind leaves all as it was.
        if model.message == nil { await load() } else { await refresh(staying: true) }
    }

    private func restore() async {
        await model.restore(from: purchases)
        await refresh(staying: true)
    }
}
