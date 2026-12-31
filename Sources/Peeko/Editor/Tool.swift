enum Tool: String, CaseIterable, Codable {
    case select, arrow, line, pen, rect, ellipse, text, counter, highlight, pixelate, spotlight, crop, image
    /// 찍을 때 함께 담은 포인터. 도구 막대에는 없다.
    case pointer

    /// 없으면 ToolIcon이 직접 그린다.
    var symbol: String? {
        switch self {
        case .select: "cursorarrow"
        case .arrow: "arrow.up.right"
        case .line: "line.diagonal"
        case .pen: "scribble.variable"
        case .rect: "rectangle"
        case .ellipse: "circle"
        case .text: "textformat"
        case .counter: "1.circle.fill"
        case .highlight: "highlighter"
        case .pixelate: "mosaic.fill"
        case .spotlight: nil
        case .crop: "crop"
        case .image: "photo.badge.plus"
        case .pointer: "cursorarrow"
        }
    }
    var title: String {
        switch self {
        case .select: L("선택")
        case .arrow: L("화살표")
        case .line: L("선")
        case .pen: L("펜")
        case .rect: L("사각형")
        case .ellipse: L("타원")
        case .text: L("텍스트")
        case .counter: L("번호")
        case .highlight: L("형광펜")
        case .pixelate: L("모자이크")
        case .spotlight: L("스포트라이트")
        case .crop: L("자르기")
        case .image: L("이미지 넣기")
        case .pointer: L("포인터")
        }
    }
    /// 한글 입력 상태에서도 듣도록 글자 대신 자판 위치로 받는 단축키.
    var key: (code: UInt16, name: String) {
        switch self {
        case .select: (9, "V")
        case .arrow: (0, "A")
        case .line: (37, "L")
        case .pen: (35, "P")
        case .rect: (15, "R")
        case .ellipse: (31, "O")
        case .text: (17, "T")
        case .counter: (45, "N")
        case .highlight: (4, "H")
        case .pixelate: (46, "M")
        case .spotlight: (1, "S")
        case .crop: (8, "C")
        case .image: (34, "I")
        case .pointer: (.max, "")
        }
    }
    /// 옵션 막대에 나오는 순서대로의 모양. symbol이 없으면 실제 표시를 작게 그려 보여 준다.
    var variants: [(value: Int, name: String, symbol: String?)] {
        switch self {
        case .arrow: [(0, L("직선"), nil), (1, L("곡선"), nil), (2, L("양쪽 화살표"), nil), (3, L("날렵하게"), nil)]
        case .pen: [(0, L("고른 선"), nil), (1, L("붓펜"), nil), (2, L("마커"), nil)]
        case .rect: [(0, L("각진 모서리"), nil), (1, L("둥근 모서리"), nil)]
        case .text: [(0, L("글자만"), nil), (1, L("외곽선"), nil), (2, L("상자"), nil), (4, L("비치는 상자"), nil), (3, L("형광 밑칠"), nil), (5, L("자판 모양"), nil)]
        case .counter: [(0, L("원"), nil), (1, L("테두리"), nil), (2, L("사각형"), nil)]
        case .highlight: [(2, L("글자 줄에 맞추기"), "character.cursor.ibeam"), (1, L("자유롭게 긋기"), "scribble.variable"), (0, L("상자"), "rectangle.fill")]
        case .pixelate: [(0, L("모자이크"), "mosaic.fill"), (1, L("흐림"), "drop.fill"), (2, L("검게 칠하기"), "rectangle.fill")]
        case .spotlight: [(0, L("사각형"), "rectangle"), (1, L("타원"), "circle"), (Lens.style, L("돋보기"), "plus.magnifyingglass")]
        default: []
        }
    }
    var hasShadow: Bool { [.arrow, .line, .pen, .rect, .ellipse, .text, .counter].contains(self) }
    var hasColor: Bool { ![.select, .pixelate, .spotlight, .crop, .image, .pointer].contains(self) }
    var hasWidth: Bool { hasColor && self != .highlight }
    var canDash: Bool { [.arrow, .line, .rect, .ellipse].contains(self) }
    var canFill: Bool { self == .rect || self == .ellipse }
}
