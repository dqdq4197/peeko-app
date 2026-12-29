@testable import PeekoCore
import Foundation

extension String {
    /// 점검에서 쓸 설정의 이름. 이름만 쓰면 지운 뒤에도 사용자의 ~/Library/Preferences에 빈 파일이 남으므로 점검 폴더에 둔다.
    var box: String { (Library.apart ?? FileManager.default.temporaryDirectory).appendingPathComponent("settings-" + self).path }
}
