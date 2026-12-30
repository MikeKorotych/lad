import LadCore
import SwiftUI

/// Rows that change places while one of them is dragged. The row itself goes with the pointer and the others step aside; nothing
/// around the list moves. Above it there is one more place for a row: the card of what plays now.
///
/// Until the row is let go only the drawing is shifted and the list stays as it was, so nothing can jump under the pointer.
@MainActor
final class DragOrder: ObservableObject {
    @Published private(set) var taken: String?
    @Published private(set) var isOverCard = false
    @Published fileprivate var shift = CGSize.zero
    @Published private var from = 0
    @Published private var target = 0
    /// Lies above the others until it has come to rest.
    @Published fileprivate var last: String?
    var card = CGRect.zero
    /// The height of a row with the gap after it: all of them are the same.
    static let step: CGFloat = 29
    private static let settling = Animation.spring(duration: 0.28, bounce: 0.12)

    fileprivate func offset(_ id: String, at index: Int) -> CGSize {
        if id == last { return shift }
        guard taken != nil else { return .zero }
        if index > from, index <= target { return CGSize(width: 0, height: -Self.step) }
        if index < from, index >= target { return CGSize(width: 0, height: Self.step) }
        return .zero
    }

    fileprivate func drag(_ id: String, by way: CGSize, at place: CGPoint, among ids: [String], canJoin: Bool) {
        if taken != id {
            guard let index = ids.firstIndex(of: id) else { return }
            (from, target) = (index, index)
            withAnimation(.easeOut(duration: 0.15)) { (taken, last) = (id, id) }
        }
        // Sideways it gives a little, so that it feels held; the list is about up and down.
        let isOver = canJoin && card.contains(place)
        shift = CGSize(width: isOver ? way.width * 0.5 : way.width * 0.12, height: canJoin ? way.height : max(way.height, -CGFloat(from) * Self.step - 8))
        let new = isOver ? from : min(ids.count - 1, max(0, from + Int((way.height / Self.step).rounded())))
        if isOver != isOverCard { withAnimation(.easeOut(duration: 0.15)) { isOverCard = isOver } }
        if new != target { withAnimation(.spring(duration: 0.25, bounce: 0.1)) { target = new } }
    }

    fileprivate func drop(_ id: String, among ids: [String], move: (String, String) -> Void) -> Bool {
        guard taken == id else { return false }
        let isJoined = isOverCard
        // The list gets its new order and the shifts go away in one animation, so together they only close the last bit of the way.
        withAnimation(Self.settling, completionCriteria: .logicallyComplete) {
            if !isJoined, target != from, ids.indices.contains(target) { move(id, ids[target]) }
            (taken, isOverCard, shift) = (nil, false, .zero)
        } completion: { if self.taken == nil { self.last = nil } }
        return isJoined
    }
}

/// A row that can be taken anywhere.
struct Draggable: ViewModifier {
    let id: String, ids: [String]
    @ObservedObject var order: DragOrder
    let canJoin: Bool
    let move: (String, String) -> Void, done: (_ isJoined: Bool) -> Void

    func body(content: Content) -> some View {
        let isTaken = order.taken == id
        content
            // What letting go will do is written on the row itself: there nothing can cover it.
            .overlay(alignment: .trailing) {
                if isTaken, order.isOverCard {
                    Label(t("Грати разом", "Play together"), systemImage: "plus.circle.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(Theme.accent).padding(.trailing, 10).transition(.opacity)
                }
            }
            .background {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.22), radius: 7, y: 3).opacity(isTaken ? 1 : 0)
            }
            .offset(order.offset(id, at: ids.firstIndex(of: id) ?? 0))
            .zIndex(order.last == id ? 1 : 0)
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { order.drag(id, by: $0.translation, at: $0.location, among: ids, canJoin: canJoin) }
                .onEnded { _ in done(order.drop(id, among: ids, move: move)) })
    }
}
