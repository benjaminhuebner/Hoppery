//
//  FeaturedHero.swift
//  Hoppery
//
//  Created by Benjamin Hübner on 17.11.26.
//

import BrewCore
import BrewDesign
import SwiftUI

/// Discover's featured carousel, no autoplay: each card pairs an app's real window with its text on a material over
/// the same picture out of focus, and the neighbors peek in from the margins. Arrows, dots, previews, arrow keys and
/// swipes move one scroll position with one animation; slots repeat (`CarouselSlot`) so it loops endlessly. Without
/// screenshots, the first candidate is an icon card of the same size.
struct FeaturedHero: View {
    /// The ground of the card without a screenshot.
    static let stage = Color.brewFill
    /// The card's corner radius; nonisolated for `HeroCardShape`.
    nonisolated static let cornerRadius: CGFloat = 22
    /// The size a page decodes its screenshot at; the loader decodes the first page's screenshot at the same size.
    static let screenshotPixelSize: CGFloat = 1800

    #if DEBUG
    /// `-debugHideHeroArrows YES`: the arrows are invisible (still there for accessibility), for clean screenshots.
    static let hidesArrows = UserDefaults.standard.bool(forKey: "debugHideHeroArrows")
    #else
    static let hidesArrows = false
    #endif

    /// The loader of the featured pages. The page reads it, so Trending doesn't show the same apps.
    static var loader: HeroLoader { .named("discover", limit: 4, maxPixelSize: screenshotPixelSize) }

    /// Starts (or refreshes) the lookup of the featured pages for the current catalog.
    static func load(model: HopperyModel) {
        loader.load(candidates(model: model), model: model)
    }

    var body: some View {
        let state = Self.loader.state
        content(state)
            .arrivalAnimation(value: state.phase)
    }

    @ViewBuilder
    private func content(_ state: HeroLoader.State) -> some View {
        switch state {
        case .carousel(let items) where !items.isEmpty:
            // A new list of pages is a new carousel: it starts on its first page.
            FeaturedCarousel(items: items)
                .id(items.map(\.id))
                .transition(.opacity)
        case .fallback(let app):
            VStack(spacing: 0) {
                FeaturedIconCard(app: app)
                    .padding(.horizontal, Theme.Spacing.pageMargin)
                Color.clear.frame(height: HeroGeometry.dotsHeight)
            }
            .transition(.opacity)
        case .empty:
            EmptyView()
        case .loading, .carousel:
            VStack(spacing: 0) {
                SkeletonShape(height: HeroGeometry.cardHeight, radius: Self.cornerRadius)
                    .padding(.horizontal, Theme.Spacing.pageMargin)
                Color.clear.frame(height: HeroGeometry.dotsHeight)
            }
            .transition(.opacity)
            .accessibilityElement()
            .accessibilityLabel(localized("Loading featured apps"))
        }
    }

    /// The curated stories' apps first, then the most installed apps; pages need a clean screenshot. No channel
    /// variants (`firefox@nightly`): the hero features apps, not their beta builds.
    private static func candidates(model: HopperyModel) -> [CatalogApp] {
        var seen = Set<AppID>()
        var out: [CatalogApp] = []
        func add(_ app: CatalogApp) {
            guard !app.isCommandLine, !app.isChannelVariant, model.isVisible(app), seen.insert(app.id).inserted else { return }
            out.append(app)
        }
        for story in model.visibleStories {
            story.appIDs.compactMap { model.app($0) }.forEach(add)
        }
        model.chart(.topCasks, limit: 20).map(\.app).forEach(add)
        return out
    }
}

// MARK: - The carousel

/// The featured pages side by side: the shown card between the page margins, the previous and the next one looking in
/// from them. It owns where it stands; `FeaturedHero` makes a new one when the list of pages changes.
private struct FeaturedCarousel: View {
    let items: [HeroItem]
    /// The pages several times over (`CarouselSlot`).
    private let slots: [CarouselSlot]

    /// The shown card: a `CarouselSlot`'s id. Nil until the first change, which means the first page in the middle copy.
    @State private var current: String?
    /// Where the scroll view stands. It starts on the middle copy's first page as initial state, which the scroll
    /// view takes with its first layout (a `scrollTo` right after appearing comes too early), and follows `current`.
    @State private var position: ScrollPosition
    /// The card the carousel last came to rest on (`settle`; nil: the home card). The cards and lockups around it
    /// are made while the carousel stands, so a click on an arrow builds nothing in the first frame of the turn
    /// (made around the shown card instead, each turn hitched).
    @State private var anchor: String?
    /// Moves `anchor` a moment after the carousel came to rest (`settle`); a new turn cancels it.
    @State private var anchorUpdate: Task<Void, Never>?
    /// Whether the carousel is being swiped right now (`CarouselMotion`).
    @State private var motion = CarouselMotion()
    /// The featured apps' download sizes, looked up once for all copies of a card: a lockup that is made when its
    /// card comes near shows its facts complete in its first frame.
    @State private var sizes: [AppID: Int64] = [:]
    /// The scroll view's width, for the neighbours' places in the page margins.
    @State private var width: CGFloat = 0
    @EnvironmentModel private var model

    init(items: [HeroItem]) {
        self.items = items
        let slots = CarouselSlot.slots(for: items)
        self.slots = slots
        _position = State(initialValue: ScrollPosition(id: CarouselSlot.home(in: slots).id, anchor: .center))
    }

    var body: some View {
        let shown = slots.first { $0.id == current } ?? CarouselSlot.home(in: slots)
        // The same page's card in the middle copy: where the carousel moves back to once it rests (`settle`).
        let rest = slots.first { $0.isHome && $0.page == shown.page } ?? shown
        let anchored = slots.first { $0.id == anchor } ?? CarouselSlot.home(in: slots)
        let index = shown.page
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                // Not lazy: every slot has its place, so the scroll offsets never depend on what is built. Only slots
                // that can come into view hold a card (near `anchor`, beside the shown one, around `settle`); a card in
                // every slot hitched each time the page scrolled back to the hero.
                HStack(spacing: HeroGeometry.cardGap) {
                    ForEach(slots) { slot in
                        let isShown = slot.id == shown.id
                        // One view per slot whatever it holds (a row of a constant shape for `ForEach`).
                        ZStack {
                            // `rest` only when the turn leaves the middle copy: otherwise it is the shown card, and
                            // the cards two beyond it would be made in the turn's first frame after all.
                            if slot.isNear(anchored, pages: items.count)
                                || (rest.id != shown.id && slot.isNear(rest, pages: items.count))
                                || slot.distance(to: shown, pages: items.count) <= 1 {
                                FeaturedCard(item: slot.item, size: sizes[slot.item.app.id],
                                             showsLockup: isShown || slot.isBeside(anchored, pages: items.count))
                                    .disabled(!isShown)
                                    .accessibilityHidden(!isShown)
                                    .overlay { HeroPreviewVeil(isOn: !isShown) }
                                    .brewAnimation(Theme.Motion.page, value: isShown)
                                    // A card that comes into being while the carousel pages is simply there.
                                    .transition(.identity)
                            }
                        }
                        .frame(height: HeroGeometry.cardHeight)
                        .containerRelativeFrame(.horizontal)
                        .id(slot.id)
                    }
                }
                .scrollTargetLayout()
                // A trackpad swipe pages by AppKit's own swipe tracking, which follows the fingers and finishes the
                // turn from the swipe's speed; scrolling with snapping is left for a mouse and for "Swipe between
                // pages" turned off.
                .pageSwipeTracking(pitch: { motion.pitch }) { began in
                    motion.isSwiping = began
                    motion.isUnderHand = began
                    guard began else { return }
                    anchorUpdate?.cancel()
                    motion.swipeStart = current ?? CarouselSlot.home(in: slots).id
                } onPage: { pages in
                    if let start = slots.firstIndex(where: { $0.id == motion.swipeStart }),
                       slots.indices.contains(start + pages) {
                        current = slots[start + pages].id
                    }
                    motion.swipeStart = nil
                    settle()
                }
            }
            // The shown card stands between the page margins; the gap leaves 28 pt of its neighbours in them.
            .contentMargins(.horizontal, Theme.Spacing.pageMargin, for: .scrollContent)
            // A light swipe pages (`SwipePaging`); one card per swipe at most.
            .swipePaging(.viewAligned(step: nil, limitBehavior: .alwaysByOne))
            .scrollPosition($position, anchor: .center)
            .scrollIndicators(.never)
            // A click on a neighbour where it shows in the page margin pages to it. There the scroll view's content
            // takes no clicks, but the scroll view itself does; a view laid over it would take the swipes too.
            .onTapGesture(coordinateSpace: .local) { location in
                let preview = Theme.Spacing.pageMargin - HeroGeometry.cardGap
                if location.x < preview {
                    step(-1, in: slots, from: shown)
                } else if location.x > width - preview {
                    step(1, in: slots, from: shown)
                }
            }
            .frame(height: HeroGeometry.cardHeight)
            .task(id: items.map(\.id)) {
                for item in items where sizes[item.app.id] == nil {
                    if let size = await model.downloadSize(for: item.app.id) { sizes[item.app.id] = size }
                }
            }
            .onScrollPhaseChange { _, phase in
                // The swipe tracking moves the row itself and settles it when it rests.
                guard !motion.isSwiping else { return }
                motion.isUnderHand = phase == .tracking || phase == .interacting || phase == .decelerating
                if phase == .idle { settle() } else { anchorUpdate?.cancel() }
            }
            // While it is swiped, the card nearest the middle is the shown one, worked out from the offset and only
            // while under the hand or coasting: the scroll view's own position is unreliable at rest (during the
            // first layout it names a card of another copy), and during a paging animation the shown card is already
            // the one it is heading for.
            .onScrollGeometryChange(for: Int.self) { geometry in
                CarouselSlot.index(at: geometry)
            } action: { _, index in
                guard motion.isUnderHand, slots.indices.contains(index), slots[index].id != current else { return }
                current = slots[index].id
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.containerSize.width + HeroGeometry.cardGap
            } action: { _, pitch in
                motion.pitch = pitch
            }
            // A scroll view keeps its offset when its width changes, which puts another card in the middle; the shown
            // card is put back in the same update.
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
                width = newWidth
                place(shown.id)
            }
            // The same when the insets change: on macOS 26 the scroll view gets the sidebar's width as its leading
            // inset only after its first layout, which left the shown card under the sidebar at launch.
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentInsets.leading + geometry.contentInsets.trailing
            } action: { _, _ in
                place(shown.id)
            }
            // The arrows straddle the card's edges, half over the page margin, centered on its height; a click pages
            // with the swipe's motion.
            .overlay {
                if items.count > 1 {
                    HStack {
                        pageButton(next: false) { step(-1, in: slots, from: shown) }
                        Spacer(minLength: 0)
                        pageButton(next: true) { step(1, in: slots, from: shown) }
                    }
                    .padding(.horizontal, Theme.Spacing.pageMargin - HeroGeometry.arrowSize / 2)
                    // Glass lightly tinted with the action color and dark chevrons, in both appearances.
                    .environment(\.colorScheme, .light)
                    .opacity(FeaturedHero.hidesArrows ? 0.001 : 1)
                }
            }
            // One control for the keyboard and VoiceOver: focused, ← and → page; VoiceOver adjusts it. It takes focus
            // the way a button does (`.activate`), by Tab only: with plain `.focusable()` a click on an arrow focused
            // the whole carousel and drew a focus ring around the card.
            .focusable(interactions: .activate)
            .contentShape(.focusEffect, HeroCardShape(inset: Theme.Spacing.pageMargin))
            .onKeyPress(.leftArrow) {
                step(-1, in: slots, from: shown)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                step(1, in: slots, from: shown)
                return .handled
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(localized("Featured Apps"))
            .accessibilityValue(localized("\(items[index].app.name), \(index + 1) of \(items.count)"))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: step(1, in: slots, from: shown)
                case .decrement: step(-1, in: slots, from: shown)
                @unknown default: break
                }
            }

            if items.count > 1 {
                HeroDots(items: items, selected: items[index].id) { id in
                    if let page = items.firstIndex(where: { $0.id == id }) { show(page: page, in: slots, from: shown) }
                }
                    // The dots' 16 pt hit areas reach 5 pt past the 6 pt dots; the row keeps the 20 pt the
                    // placeholder reserves (14 pt gap, 6 pt dots).
                    .frame(height: 16)
                    .padding(.top, HeroGeometry.dotsGap - 5)
                    .padding(.bottom, -5)
            } else {
                Color.clear.frame(height: HeroGeometry.dotsHeight)
            }
        }
    }

    private func pageButton(next: Bool, action: @escaping () -> Void) -> some View {
        GlassCircleButton(
            systemImage: next ? "chevron.right" : "chevron.left",
            label: next ? String(localized: "Next", bundle: #bundle) : String(localized: "Previous", bundle: #bundle),
            diameter: HeroGeometry.arrowSize, symbolSize: 15, tint: Color.brewAction.opacity(HeroGeometry.arrowTint),
            action: action
        )
        .accessibilityLabel(next ? localized("Next featured app") : localized("Previous featured app"))
    }

    /// One card on, or back. The copies of the pages make that endless in both directions.
    private func step(_ delta: Int, in slots: [CarouselSlot], from shown: CarouselSlot) {
        guard let at = slots.firstIndex(where: { $0.id == shown.id }), slots.indices.contains(at + delta) else { return }
        show(slots[at + delta].id)
    }

    /// To the card of `page` that is nearest to the shown one (the dots).
    private func show(page: Int, in slots: [CarouselSlot], from shown: CarouselSlot) {
        guard let at = slots.firstIndex(where: { $0.id == shown.id }) else { return }
        let nearest = slots.indices.filter { slots[$0].page == page }.min { abs($0 - at) < abs($1 - at) }
        if let nearest { show(slots[nearest].id) }
    }

    private func show(_ id: String) {
        withBrewAnimation(Theme.Motion.page) {
            current = id
            position.scrollTo(id: id, anchor: .center)
        }
    }

    /// Puts a card in the middle without animation.
    private func place(_ id: String) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { position.scrollTo(id: id, anchor: .center) }
    }

    /// Once a page change has come to rest: back to the same page's card in the middle copy, without animation, so
    /// there are always cards on both sides. The copies are identical, so nothing moves on screen. Then, 0.25 s later,
    /// the cards and lockups around the card it rests on are made (`anchor`), none of them in view yet. The wait is
    /// needed because the scroll view reports idle while the turn's spring (0.45 s) still moves.
    private func settle() {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            if let shown = slots.first(where: { $0.id == current }), !shown.isHome,
               let home = slots.first(where: { $0.isHome && $0.page == shown.page }) {
                current = home.id
                position.scrollTo(id: home.id, anchor: .center)
            }
        }
        anchorUpdate?.cancel()
        let rested = current
        anchorUpdate = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, current == rested else { return }
            withTransaction(transaction) { anchor = rested }
        }
    }
}

// MARK: - Geometry

/// The hero card's measurements. The placeholders use the same ones, so nothing jumps when the pages arrive.
enum HeroGeometry {
    /// The page's column width assumed before the first measurement (a 1240 pt window).
    static let defaultWidth: CGFloat = 940
    /// The card's height, whatever its width.
    static let cardHeight: CGFloat = 340
    /// The picture's field in a card `width` wide: a screenshot's shape (16:10) at the card's height, and never more
    /// than 0.6 of the card, so the text keeps its field in a narrow window.
    static func pictureWidth(inCard width: CGFloat) -> CGFloat {
        min((cardHeight * 1.6).rounded(), (width * 0.6).rounded())
    }
    /// The text field's padding.
    static let lockupInset: CGFloat = 28
    /// The icon in the text field.
    static let lockupIcon: CGFloat = Theme.IconSize.list
    /// The round arrows' diameter; half of it lies over the page margin.
    static let arrowSize: CGFloat = 40
    /// Between the shown card and its neighbours. With the 40 pt page margin, 28 pt of each neighbour shows.
    static let cardGap: CGFloat = Theme.Spacing.m
    /// How much of the action yellow tints the arrows' glass.
    static let arrowTint: Double = 0.4
    /// How much of the window's ground lies over the previous and the next card.
    static let previewDim: Double = 0.5
    /// Card to the page dots.
    static let dotsGap: CGFloat = 14
    /// What the dots take under the card: the gap and the 6 pt dots.
    static let dotsHeight: CGFloat = dotsGap + 6
}

/// One card of the carousel. The featured pages are laid out several times over, so the shown card always has a
/// previous and a next one beside it and paging never reaches an end; after each change the carousel moves back to
/// the same page in the middle copy (`FeaturedCarousel.settle`).
private struct CarouselSlot: Identifiable {
    /// Which copy of the pages.
    let copy: Int
    /// The page's index among the featured pages.
    let page: Int
    let item: HeroItem
    /// Whether this is the middle copy, where the carousel rests.
    let isHome: Bool

    var id: String { "\(copy)#\(item.id)" }

    /// The pages an odd number of times, with at least eight cards on each side of the middle copy (more than
    /// anyone pages before the carousel comes to rest once). A single page stands alone.
    static func slots(for items: [HeroItem]) -> [CarouselSlot] {
        guard items.count > 1 else {
            return items.map { CarouselSlot(copy: 0, page: 0, item: $0, isHome: true) }
        }
        let side = (8 + items.count - 1) / items.count
        return (0 ..< 2 * side + 1).flatMap { copy in
            items.enumerated().map { page, item in
                CarouselSlot(copy: copy, page: page, item: item, isHome: copy == side)
            }
        }
    }

    /// The index of the card nearest the scroll view's middle: its offset in cards. A card is as wide as the scroll
    /// view's container (the width between its content margins and the sidebar's inset, which
    /// `containerRelativeFrame` gives the cards), and the offset starts at minus the leading inset.
    static func index(at geometry: ScrollGeometry) -> Int {
        let pitch = geometry.containerSize.width + HeroGeometry.cardGap
        guard pitch > 0 else { return 0 }
        return Int(((geometry.contentOffset.x + geometry.contentInsets.leading) / pitch).rounded())
    }

    /// Whether this slot is the one of `shown` or within two of it. Only those can come into view before the
    /// carousel rests again (a dot jumps two pages at most), so only they hold a card.
    func isNear(_ shown: CarouselSlot, pages: Int) -> Bool {
        distance(to: shown, pages: pages) <= 2
    }

    /// How many cards this slot is away from `other` (0: the same slot).
    func distance(to other: CarouselSlot, pages: Int) -> Int {
        abs((copy - other.copy) * pages + page - other.page)
    }

    /// Whether this slot is the one of `shown` (the card the carousel rests on), the one before or the one after it:
    /// besides the shown card, the only cards with a lockup, since a turn by one card brings the neighbour's lockup
    /// into view. Lockups are costly in a scrolling page; a card two away gets its lockup when it becomes the shown
    /// one.
    func isBeside(_ shown: CarouselSlot, pages: Int) -> Bool {
        distance(to: shown, pages: pages) <= 1
    }

    /// The first page's card in the middle copy. `slots` is never empty.
    static func home(in slots: [CarouselSlot]) -> CarouselSlot {
        slots.first(where: \.isHome) ?? slots[0]
    }
}

/// Whether the carousel's scroll view is under the hand or coasting after a swipe (not: in a paging animation). A
/// reference, so the scroll geometry's action reads what the phase change wrote a moment before, without a view
/// update between.
@MainActor
private final class CarouselMotion {
    var isUnderHand = false
    /// A trackpad swipe moves the row (`pageSwipeTracking`), until it rests on a card.
    var isSwiping = false
    /// One card's place to the next one's, for a trackpad swipe (`pageSwipeTracking`).
    var pitch: CGFloat = 0
    /// The card shown when the trackpad swipe began.
    var swipeStart: String?
}

/// Over a card that is the previous or the next one: veils it with the window's own ground, so the neighbours step
/// back pale in a light window and dark in a dark one.
private struct HeroPreviewVeil: View {
    let isOn: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: FeaturedHero.cornerRadius, style: .continuous)
            .fill(Color.brewCanvas.opacity(isOn ? HeroGeometry.previewDim : 0))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The card inside a full-width page (`inset` from the left and right edges), for the focus ring.
nonisolated private struct HeroCardShape: Shape {
    let inset: CGFloat

    func path(in rect: CGRect) -> Path {
        RoundedRectangle(cornerRadius: FeaturedHero.cornerRadius, style: .continuous)
            .path(in: rect.insetBy(dx: inset, dy: 0))
    }
}

// MARK: - The card

/// One featured app: its window in a field of a screenshot's shape, beside the lockup on macOS's material over the
/// same picture out of focus.
private struct FeaturedCard: View {
    let item: HeroItem
    /// The app's download size, when it is known.
    var size: Int64?
    /// Whether the card has its lockup (`CarouselSlot.isBeside`); a card that isn't about to come into view is the
    /// picture alone.
    var showsLockup = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FeaturedHero.cornerRadius, style: .continuous)
        HStack(spacing: 0) {
            ArtworkView(url: item.screenshotURL, maxPixelSize: FeaturedHero.screenshotPixelSize, zoomsOnHover: false)
                .containerRelativeFrame(.horizontal) { length, _ in
                    HeroGeometry.pictureWidth(inCard: length - 2 * Theme.Spacing.pageMargin)
                }
                .frame(height: HeroGeometry.cardHeight)
                // Opaque under a screenshot with transparent parts.
                .background(Color.white)
                .clipped()
                .allowsHitTesting(false)
            Group {
                if showsLockup {
                    FeaturedLockup(app: item.app, size: size)
                } else {
                    Color.clear
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                SoftPicture(url: item.screenshotURL, radius: 10)
                    .overlay { Rectangle().fill(.regularMaterial) }
                    // A click on the field's free space reaches the card's link behind it.
                    .allowsHitTesting(false)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: HeroGeometry.cardHeight)
        // The whole card opens the product page; the buttons are their own.
        .background { ProductLinkLayer(app: item.app) }
        .contentShape(shape)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.brewHairline, lineWidth: 1).allowsHitTesting(false) }
        .appContextMenu(item.app)
    }
}

/// The card's text field: the app's icon and name, one sentence, two lines of facts, and at its foot Get (or Open)
/// and Details. The text has the window's own text colors, since the field is macOS's material.
private struct FeaturedLockup: View {
    let app: CatalogApp
    /// The app's download size, when it is known (looked up by whoever shows the lockup).
    let size: Int64?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                AppIconView(app: app, size: HeroGeometry.lockupIcon)
                    // Icons carry their own margin (a tenth of the frame): the icon's edge stands on the text's.
                    .padding(.leading, -HeroGeometry.lockupIcon * 0.1)
                    .padding(.top, -HeroGeometry.lockupIcon * 0.1)
                    .accessibilityHidden(true)
                // One line, so the field's height holds in the narrowest window: a long name gets a little
                // smaller instead of a second line.
                Text(app.name)
                    .font(Theme.Typography.heroTitle)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.top, Theme.Spacing.s)
                if let line = app.displaySubtitle, !line.isEmpty {
                    // A second line rather than "…" in a narrow window.
                    Text(line)
                        .font(.system(size: 15))
                        .foregroundStyle(.primary.opacity(0.86))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, Theme.Spacing.xs)
                }
                VStack(alignment: .leading, spacing: 0) {
                    if let downloads {
                        Text(downloads).lineLimit(1)
                    }
                    // As much of the second line as the width holds: size and who makes it, or the size alone.
                    if let full = sizeAndMaker.first {
                        ViewThatFits(in: .horizontal) {
                            ForEach(sizeAndMaker, id: \.self) { line in
                                Text(line).lineLimit(1).fixedSize()
                            }
                            Text(full).lineLimit(1)
                        }
                    }
                }
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
                .padding(.top, Theme.Spacing.s)
            }
            .allowsHitTesting(false)
            Spacer(minLength: Theme.Spacing.m)
            // Where both don't fit (the narrowest window), Details gives way: the whole card opens the page too.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: Theme.Spacing.s) {
                    GetButton(app: app, size: .large)
                    detailsButton
                }
                GetButton(app: app, size: .large)
            }
        }
        .padding(HeroGeometry.lockupInset)
    }

    private var detailsButton: some View {
        NavigationLink(value: app.id) {
            Text("Details", bundle: #bundle)
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, Theme.Spacing.xs)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .accessibilityHint(localized("Shows details"))
    }

    /// "14,300 downloads this month".
    private var downloads: String? {
        app.installs30d.map {
            String(localized: "\($0) downloads this month", bundle: #bundle, locale: Formatters.locale)
        }
    }

    /// The second line of facts, longest first: "305 MB · by Turing Software", then "305 MB" (or the maker alone).
    private var sizeAndMaker: [String] {
        let maker = FeaturedFacts.maker(of: app).map {
            String(localized: "by \($0)", bundle: #bundle, comment: "Who makes an app: a developer or a website.")
        }
        let parts = [size.map { Formatters.byteSize($0) }, maker].compactMap { $0 }
        guard !parts.isEmpty else { return [] }
        return parts.count == 2 ? [parts.joined(separator: " · "), parts[0]] : parts
    }
}

/// Who makes the app: the developer's name, or the website it comes from ("jellyfin.org").
enum FeaturedFacts {
    static func maker(of app: CatalogApp) -> String? {
        if let developer = app.developer, !developer.isEmpty { return developer }
        guard let host = app.homepage?.hostWithoutWWW else { return nil }
        return host == "github.com" ? nil : host
    }
}

// MARK: - Page dots

/// One dot per featured app under the card: the shown one a 20 × 6 capsule in primary, the others 6 pt dots in
/// secondary (primary on hover); each a button with a 16 pt hit area that jumps to its app. The capsule's width
/// animates as the pages change.
private struct HeroDots: View {
    let items: [HeroItem]
    let selected: String
    let select: (String) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                HeroDot(name: item.app.name, isOn: item.id == selected) { select(item.id) }
            }
        }
        .brewAnimation(Theme.Motion.page, value: selected)
    }
}

private struct HeroDot: View {
    let name: String
    let isOn: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let width: CGFloat = isOn ? 20 : 6
        Button(action: action) {
            Capsule()
                .fill(isOn || isHovered ? Color.brewTextPrimary : Color.brewTextSecondary)
                .frame(width: width, height: 6)
                // 5 pt on each side: dots 10 pt apart, the hit area at least 16 × 16.
                .frame(width: width + 10, height: 16)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .brewAnimation(Theme.Motion.hover, value: isHovered)
        .help(name)
        .accessibilityLabel(localized("Show \(name)"))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Without screenshots

/// The featured card for an app without a usable screenshot: the same card and lockup, with the icon on a plain
/// ground instead of the picture.
private struct FeaturedIconCard: View {
    let app: CatalogApp

    @EnvironmentModel private var model
    @State private var size: Int64?

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: FeaturedHero.cornerRadius, style: .continuous)
        HStack(spacing: 0) {
            FeaturedHero.stage
                .overlay {
                    AppIconView(app: app, size: Theme.IconSize.product)
                        .accessibilityHidden(true)
                }
                .containerRelativeFrame(.horizontal) { length, _ in
                    HeroGeometry.pictureWidth(inCard: length - 2 * Theme.Spacing.pageMargin)
                }
                .allowsHitTesting(false)
            FeaturedLockup(app: app, size: size)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(Color.brewSurface)
        }
            .background { ProductLinkLayer(app: app) }
            .frame(height: HeroGeometry.cardHeight)
            .task(id: app.id) { size = await model.downloadSize(for: app.id) }
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.brewHairline, lineWidth: 1) }
            .appContextMenu(app)
    }
}

#Preview("Featured, icon card") {
    ScrollView {
        FeaturedIconCard(app: SampleData.app("raycast"))
            .padding(.horizontal, Theme.Spacing.pageMargin)
    }
    .frame(width: 960, height: 420)
    .environment(HopperyModel.preview())
}
