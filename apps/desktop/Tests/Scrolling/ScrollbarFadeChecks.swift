import Foundation

func checkScrollbarFade() {
    var fade = ScrollbarFade()
    func opacity(_ time: TimeInterval) -> Double {
        fade.opacity(at: time, reduceMotion: false)
    }
    precondition(opacity(0) == 0 && fade.nextUpdate(at: 0, reduceMotion: false) == nil)
    fade.show(at: 0, pinned: false)
    precondition(opacity(0) == 0 && opacity(0.05) == 0.75)
    fade.show(at: 0.05, pinned: false)
    precondition(opacity(0.1) == 1, "스크롤 중 페이드인이 반복됨")

    fade.show(at: 1, pinned: false)
    precondition(opacity(1.39) == 1 && abs(opacity(1.51) - 0.5) < 0.001)
    precondition(opacity(1.63) == 0 && fade.nextUpdate(at: 1.63, reduceMotion: false) == nil)
    let before = opacity(1.5)
    fade.show(at: 1.5, pinned: false)
    precondition(abs(opacity(1.5) - before) < 0.001 && opacity(1.55) > before && opacity(1.61) == 1)

    fade.show(at: 1.7, pinned: true)
    precondition(opacity(5) == 1 && fade.nextUpdate(at: 5, reduceMotion: false) == nil)
    fade.show(at: 5, pinned: false)
    precondition(opacity(5.39) == 1 && opacity(5.63) == 0)
    fade.show(at: 6, pinned: false)
    precondition(fade.opacity(at: 6, reduceMotion: true) == 1)
    precondition(fade.opacity(at: 6.39, reduceMotion: true) == 1)
    precondition(fade.opacity(at: 6.41, reduceMotion: true) == 0)
    print("스크롤 막대 표시·유지·재입력·포인터 고정·동작 줄이기 통과")
}
