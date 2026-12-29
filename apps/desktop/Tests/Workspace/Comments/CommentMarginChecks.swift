import CoreGraphics

func checkCommentMarginPlacement() {
    let clip = CGRect(x: 0, y: 20, width: 1000, height: 500)
    let mark = CGRect(x: 60, y: 110, width: 70, height: 25)
    let short = CGRect(x: 0, y: 110, width: 320, height: 25)
    let long = CGRect(x: 0, y: 165, width: 760, height: 25)
    for width: CGFloat in [CommentMarginPlacement.width, 334] {
        func frame(_ viewport: CGRect = clip, height: CGFloat = 112, below: CGFloat = clip.minY,
                   occupied: [CGRect] = [short]) -> CGRect? {
            CommentMarginPlacement.frame(in: viewport, mark: mark, height: height, below: below,
                                         occupied: occupied, width: width)
        }
        guard let first = frame(), let next = frame(below: first.maxY + 8) else {
            preconditionFailure("여백에 두 토의가 들어갈 공간이 있습니다.")
        }
        precondition(first.minX > short.maxX && first.maxY < next.minY && first.width == width)
        precondition(clip.contains(first) && clip.contains(next))
        precondition(frame(occupied: [short, long]) == nil)
        precondition(frame(height: 44, occupied: [short, long]) != nil)
        precondition(frame(height: clip.height) == nil)
        precondition(frame(CGRect(x: 0, y: 20, width: 640, height: 500)) == nil)
        precondition(frame(clip.offsetBy(dx: 0, dy: 500)) == nil)
    }
}
