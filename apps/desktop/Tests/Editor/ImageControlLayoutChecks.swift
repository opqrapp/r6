import CoreGraphics

func checkImageControlLayout() {
    precondition(ImageControlLayout.resizedWidth(from: 190, delta: 130, maximum: 480) == 320)
    precondition(ImageControlLayout.resizedWidth(from: 190, delta: 130, maximum: 210) == 210)
    precondition(ImageControlLayout.resizedWidth(from: 320, delta: -1000, maximum: 480) == 48)
    precondition(ImageControlLayout.resizedWidth(from: 190, delta: .greatestFiniteMagnitude, maximum: 480) == 480)
    precondition(ImageControlLayout.resizedWidth(from: 190, delta: .nan, maximum: 480) == 190)
    let visible = CGRect(x: 0, y: 0, width: 600, height: 480)
    for width in [48, 60, 120, 190, 320, 480] {
        for height: CGFloat in [16, 32, 64, 112, 118.75, 120, 190, 960] {
            let image = CGRect(x: 10, y: 10, width: CGFloat(width), height: height)
            for last in [true, false] {
                let layout = ImageControlLayout(pixels: image, visible: visible, endOfRow: last,
                                                editing: true, resizable: true)
                precondition(image.contains(layout.grip) && layout.grip.maxX == image.maxX)
                precondition(visible.contains(layout.toolbar) && !layout.toolbar.intersects(layout.grip))
                precondition(last || layout.toolbar.maxX <= image.maxX)
                if width == 190 && height == 118.75 { precondition(!layout.compact) }
            }
        }
    }
    let portrait = CGRect(x: 32, y: -400, width: 48, height: 960)
    for editing in [true, false] {
        let layout = ImageControlLayout(pixels: portrait, visible: visible, endOfRow: true,
                                        editing: editing, resizable: false)
        precondition(layout.grip.isNull && !layout.toolbar.isNull)
    }
}
