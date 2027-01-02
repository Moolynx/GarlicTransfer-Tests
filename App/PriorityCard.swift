import SwiftUI
import GarlicCore

/// The plan of a GarlicSaves account in words.
struct PriorityWords {
    /// "28 days left", "Renews in 12 days", "Ended", "None"
    let state: String
    /// "Ends 28 January 2027"
    var date = ""
    /// "Supporter, no automatic renewal"
    let detail: String
    /// It ends soon, or it has ended.
    var warns = false
    let button: LocalizedStringKey
    let note: LocalizedStringKey
    let page: URL
    /// Without a new plan, saves go into the free queue, now or in a few days.
    var isNeeded = false

    init(_ account: GarlicAccount, at now: Date = Date()) {
        func day(_ date: Date) -> String { date.formatted(date: .long, time: .omitted) }
        func days(_ count: Int) -> String { count == 1 ? "1 day" : "\(count) days" }
        let plans: LocalizedStringKey = "View plans and pricing at GarlicSaves."
        guard account.hasPriority(at: now) else {
            detail = "Saves are processed in the free queue"
            note = plans
            page = GarlicPages.plans
            isNeeded = true
            guard account.hadPriority(at: now) else {
                state = "None"
                button = "Get Priority"
                return
            }
            state = account.jobsLeft == 0 ? "Used up" : "Ended"
            date = account.jobsLeft == 0 ? "" : account.supporterUntil.map(day) ?? ""
            warns = true
            button = "Renew Priority"
            return
        }
        let renews = account.renews == true, left = account.daysLeft(at: now)
        state = account.jobsLeft.map { $0 == 1 ? "1 job left" : "\($0) jobs left" } ?? left.map { renews ? "Renews in " + days($0) : days($0) + " left" } ?? "Active"
        date = (renews ? account.nextRenewal ?? account.supporterUntil : account.supporterUntil).map { renews ? day($0) : "Ends " + day($0) } ?? ""
        detail = Self.name(account.plan) + (account.renews.map { $0 ? ", renews automatically" : ", no automatic renewal" } ?? "")
        warns = account.endsSoon(at: now)
        isNeeded = warns
        // Without a word about it from GarlicSaves, the account page is the one that knows.
        guard account.renews == false else {
            button = "Manage Priority"
            note = "Manage your subscription at GarlicSaves."
            page = GarlicPages.account
            return
        }
        button = "Renew Priority"
        note = plans
        page = GarlicPages.plans
    }

    private static func name(_ plan: PriorityPlan) -> String {
        switch plan {
        case .monthly: return "Monthly"
        case .thirtyDays: return "30-day pass"
        case .day: return "24-hour pass"
        case .supporter: return "Supporter"
        case .fourMonths: return "Four months"
        case .year: return "One year"
        case .jobs: return "Job pack"
        case .other: return "Priority plan"
        }
    }

    /// GarlicSaves counts the room of the cloud in thousands, so 25 GB are 25 GB here.
    static func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .decimal) }
}

/// What is left of something, at the end of a row. A triangle says that it needs attention.
struct LeftOver: View {
    let words: String
    var detail = ""
    var warns = false

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 7) {
                if warns { Image(systemName: "exclamationmark.triangle").font(.system(size: 14, weight: .semibold)).accessibilityHidden(true) }
                Text(verbatim: words).font(.callout.weight(.semibold))
            }.foregroundStyle(warns ? Tone.orange : Color.primary)
            if !detail.isEmpty { Text(verbatim: detail).font(.footnote).foregroundStyle(.secondary) }
        }.multilineTextAlignment(.trailing)
    }
}

/// The plan, the days that are left and the room in the cloud.
@MainActor struct PriorityCard: View {
    let account: GarlicAccount
    @ObservedObject var cloud: CloudStore
    let look: PadLook

    @ViewBuilder private var room: some View {
        if let space = cloud.space {
            let tight = space.isTight
            SettingRow(title: "Cloud Space", detail: space.used == 0 ? "No backups" : LocalizedStringKey((space.count == 1 ? "1 backup, " : "\(space.count) backups, ") + PriorityWords.size(space.used)), look: look) {
                LeftOver(words: space.left == 0 ? "No space left" : PriorityWords.size(space.left) + " left", detail: "\(space.inWords.prefix(1).uppercased() + space.inWords.dropFirst()) of \(PriorityWords.size(CloudShelf.room)) used", warns: tight)
            }.accessibilityElement(children: .combine)
            Capsule().fill(look.soft).frame(height: 8)
                .overlay { GeometryReader { place in Rectangle().fill(tight ? Tone.orange : Color.primary.opacity(0.62)).frame(width: place.size.width * space.share) } }
                .clipShape(Capsule()).padding(.horizontal, 18).padding(.bottom, 16).accessibilityHidden(true)
        } else if cloud.known, !cloud.allowed {
            SettingRow(title: "Cloud Space", detail: "Not included in this plan", look: look) { LeftOver(words: "None") }
        }
    }

    var body: some View {
        let words = PriorityWords(account)
        SettingCard(look: look) {
            SettingRow(title: "Priority", detail: LocalizedStringKey(words.detail), look: look, first: true) { LeftOver(words: words.state, detail: words.date, warns: words.warns) }
                .accessibilityElement(children: .combine)
            if account.hasPriority() { room }
            VStack(alignment: .leading, spacing: 12) {
                Link(destination: words.page) {
                    HStack(spacing: 9) {
                        Text(words.button).font(.subheadline.weight(.semibold))
                        Image(systemName: "arrow.up.right").font(.system(size: 12, weight: .semibold)).accessibilityHidden(true)
                    }
                    .foregroundStyle(words.isNeeded ? look.onButton : Color.primary).padding(.horizontal, 22).frame(minHeight: ButtonHeight.normal)
                    .background(Capsule().fill(words.isNeeded ? look.button : look.soft)).contentShape(Capsule())
                }.buttonStyle(.plain).hoverEffect(.highlight)
                Text(words.note).font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 18)
            .overlay(alignment: .top) { Rectangle().fill(look.line).frame(height: 1).padding(.horizontal, 18) }
        }
    }
}
