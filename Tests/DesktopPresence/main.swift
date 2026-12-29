import Foundation

// A foreground visit counts once, even after a temporary loss of connectivity.
var visit = DocumentVisit()
precondition(visit.request(active: false, canEdit: false, now: 0) == nil)
precondition(visit.request(active: false, canEdit: true, now: 1) == .list)
visit.acknowledged(.list, now: 1)
precondition(visit.request(active: true, canEdit: false, now: 2) == .open)
visit.acknowledged(.open, now: 2)
precondition(visit.request(active: true, canEdit: true, now: 3) == nil)
precondition(visit.request(active: true, canEdit: true, now: 17) == .list)
visit.acknowledged(.list, now: 17)
visit.refreshList()
precondition(visit.request(active: true, canEdit: false, now: 18) == nil)
precondition(visit.request(active: true, canEdit: true, now: 18) == .list)

let now = Int64(Date().timeIntervalSince1970)
let me = DocumentViewer(userID: "me", email: "me@example.invalid", openedAt: now)
let history = [
    me,
    DocumentViewer(userID: "m", email: "민지@example.invalid", openedAt: now - 300),
    DocumentViewer(userID: "j", email: "지호@example.invalid", openedAt: now - 3600)
]
let idle = PresencePerson(clientID: "1", userID: "j", email: history[2].email, role: "editor")
let live = PresencePerson(clientID: "2", userID: "j", email: history[2].email, role: "editor")
let other = PresencePerson(clientID: "3", userID: "me", email: me.email, role: "owner")
let group = PresenceBadge.merge(windows: [(idle, true), (live, false), (other, false)],
                                viewers: history, excluding: "me")
precondition(group.map(\.person.userID) == ["j", "me", "m"])
precondition(group[0].clientID == live.clientID && group[0].openedAt == history[2].openedAt)
precondition(group[0].tooltip(name: "지호").contains("따라가기"))
precondition(group[2].clientID == nil && group[2].tooltip(name: "민지").hasSuffix("전 열람"))
let departed = PresenceBadge.merge(windows: [], viewers: history, excluding: "me")
precondition(departed.map(\.person.name) == ["민지", "지호"])
precondition(departed.allSatisfy { !$0.live && !$0.tooltip(name: $0.person.name).contains("따라가기") })
let legacy = PresenceBadge.merge(windows: [(live, false)], viewers: [], excluding: "me")
precondition(legacy.first?.clientID == live.clientID && legacy.first?.openedAt == nil)

// Use local calendar days even across the year boundary.
let calendar = Calendar.current
let afternoon = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 16, minute: 10))!
let today = calendar.startOfDay(for: afternoon)
let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
let later = calendar.date(byAdding: .day, value: 2, to: today)!
let badge = PresenceBadge(person: departed[0].person, openedAt: Int64(afternoon.timeIntervalSince1970))
precondition(badge.tooltip(name: "민지", now: afternoon) == "민지 · 방금 열람")
precondition(badge.tooltip(name: "민지", now: afternoon.addingTimeInterval(3600)) == "민지 · 1시간 전 열람")
precondition(badge.tooltip(name: "민지", now: tomorrow) == "민지 · 어제 오후 4시 10분 열람")
precondition(badge.tooltip(name: "민지", now: later) == "민지 · 12월 31일 오후 4시 10분 열람")

let small = PresenceAvatarLayout(count: 4, following: false, width: 120, reserve: 120, expanded: false)
let more = PresenceAvatarLayout(count: 4, following: false, width: 120, reserve: 120, expanded: true)
precondition(small.visible == 1 && small.overflow == 3)
precondition(more.visible == 4 && more.width <= 120)
print("열람 시각 갱신, 계정별 아바타, 실시간 창 선택과 좁은 패널 검사 통과")
