import AppKit

@MainActor
final class PublicationOptions: NSObject, NSTextFieldDelegate {
    struct Draft {
        let document: String
        let version: String
        let locked: Bool
        let period: Int
        let date: Date
    }

    private enum Period: Int {
        case keep = -2, date = -1, unlimited = 0, hour = 3600, day = 86400, week = 604800
    }

    let password = NSSecureTextField()
    let lock = NSSwitch()
    private let periods = NSPopUpButton()
    let picker = NSDatePicker()
    private weak var end: NSTextField?
    private var wasLocked = false
    private var expiry: Int64 = 0
    var onChange: ((NSView) -> Void)?
    var onCancel: (() -> Void)?

    override init() {
        super.init()
        lock.target = self
        lock.action = #selector(changed(_:))
        password.delegate = self
        password.usesSingleLineMode = true
        password.setAccessibilityLabel("게시 암호")
        periods.target = self
        periods.action = #selector(changed(_:))
        picker.datePickerStyle = .textFieldAndStepper
        picker.datePickerElements = [.yearMonthDay, .hourMinute]
        picker.setAccessibilityLabel("게시 종료 날짜와 시간")
        picker.target = self
        picker.action = #selector(dateChanged)
    }

    func configure(_ state: PublicationState, draft: Draft?) {
        wasLocked = state.locked
        expiry = state.expiresAt
        lock.state = (draft?.locked ?? wasLocked) ? .on : .off
        password.stringValue = ""
        password.placeholderString = wasLocked ? "비워 두면 기존 암호 유지" : "암호 입력"
        periods.removeAllItems()
        func add(_ label: String, _ period: Period) {
            periods.addItem(withTitle: label)
            periods.lastItem?.tag = period.rawValue
        }
        if state.active { add("기존 기한 유지", .keep) }
        add("1시간", .hour)
        add("24시간", .day)
        add("7일", .week)
        add("날짜와 시간 지정", .date)
        add("기한 없음", .unlimited)
        let period: Period = state.active ? .keep : .week
        periods.selectItem(withTag: draft?.period ?? period.rawValue)
        let proposed = expiry > 0 ? Date(timeIntervalSince1970: Double(expiry)) : Date(timeIntervalSinceNow: 86400)
        picker.dateValue = draft?.date ?? proposed
    }

    func draft(document: String, version: String) -> Draft {
        Draft(document: document, version: version, locked: locked,
              period: periods.selectedTag(), date: picker.dateValue)
    }

    var locked: Bool { lock.state == .on }
    var removing: Bool { wasLocked && !locked }
    private var period: Period? { Period(rawValue: periods.selectedTag()) }
    private var picked: Int64 { Int64(picker.dateValue.timeIntervalSince1970 / 60) * 60 }
    var correctionField: NSView {
        if period == .date, Double(picked) <= Date().timeIntervalSince1970 { return picker }
        return locked ? password : periods
    }

    static func deadline(_ seconds: Int64) -> String {
        guard seconds > 0 else { return "기한 없음" }
        let date = Date(timeIntervalSince1970: Double(seconds))
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy.MM.dd HH:mm zzz"
        return "종료  " + formatter.string(from: date)
    }

    var access: String {
        locked ? "링크와 암호가 있는 사람만 읽을 수 있어요." : "링크가 있는 누구나 읽을 수 있어요."
    }

    var deadline: String {
        guard let period else { return "" }
        switch period {
        case .keep: return Self.deadline(expiry)
        case .unlimited: return "직접 게시를 중단할 때까지 열려 있어요."
        case .date: return Self.deadline(picked)
        default: return Self.deadline(Int64(Date(timeIntervalSinceNow: Double(period.rawValue)).timeIntervalSince1970))
        }
    }

    func draw(in card: PublicationCard) {
        card.option("암호 설정", lock, width: 40)
        if locked { card.add(password, height: 24) }
        card.note(access)
        card.rule()
        card.option("게시 기간", periods, width: 166)
        if period == .date { card.add(picker, height: 28) }
        end = card.note(deadline)
    }

    func apply(to request: inout PublicationRequest) throws {
        let text = password.stringValue
        if locked && (!wasLocked || !text.isEmpty) {
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, text.utf8.count <= 256 else {
                throw WorkspaceIssue("공백만으로 된 암호는 사용할 수 없어요. 256바이트 안에서 입력하세요.")
            }
            request.password = text
        } else if removing {
            request.password = ""
        }
        guard let period else { throw WorkspaceIssue("게시 기간을 선택하세요.") }
        switch period {
        case .keep: break
        case .date:
            guard Double(picked) > Date().timeIntervalSince1970 else {
                throw WorkspaceIssue("지금보다 늦은 종료 시각을 선택하세요.")
            }
            request.expiresAt = picked
        case .unlimited: request.expiresAt = 0
        default: request.duration = Int64(period.rawValue)
        }
    }

    @objc private func changed(_ sender: NSControl) {
        if !locked { password.stringValue = "" }
        if sender === lock { onChange?(locked ? password : lock) }
        else { onChange?(period == .date ? picker : periods) }
    }

    @objc private func dateChanged() {
        end?.stringValue = deadline
        end?.toolTip = deadline
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        switch command {
        case #selector(NSResponder.cancelOperation(_:)): onCancel?()
        case #selector(NSResponder.insertNewline(_:)): periods.window?.makeFirstResponder(periods)
        default: return false
        }
        return true
    }
}
