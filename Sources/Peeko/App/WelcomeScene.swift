import SwiftUI

/// 권한을 기다리는 동안 흐리게 보이는 화면. 여행 앱이 떠 있는 그림이고, 실제 화면은 읽지 않는다.
struct WelcomeScene: View {
    static let size = CGSize(width: 560, height: 540), window = CGRect(x: 65, y: 96, width: 430, height: 300)
    var body: some View {
        let w = Self.window
        HStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    Color(red: 0.66, green: 0.83, blue: 0.95).frame(height: 138)
                    Color(red: 0.36, green: 0.62, blue: 0.76).frame(height: 48)
                    Color(red: 0.94, green: 0.87, blue: 0.73)
                }
                Circle().fill(Color(red: 1, green: 0.95, blue: 0.78)).frame(width: 30, height: 30).offset(x: 22, y: 30)
                UnevenRoundedRectangle(topLeadingRadius: 34, topTrailingRadius: 34).fill(Color(red: 0.41, green: 0.61, blue: 0.5)).frame(width: 112, height: 36).offset(x: 88, y: 78 + 24)
            }.frame(width: 186, height: w.height, alignment: .topLeading).clipped()
            VStack(alignment: .leading, spacing: 0) {
                Text("가을 여행").font(.system(size: 11)).foregroundStyle(Color(white: 0.5))
                Text("제주 3일").font(.system(size: 19, weight: .bold)).padding(.top, 3).padding(.bottom, 12)
                plan(L("협재 해변"), L("1일차")); plan(L("오름 산책"), L("2일차"))
                Text("일정 저장").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.white).frame(maxWidth: .infinity).frame(height: 32)
                    .background(Color(red: 0.07, green: 0.53, blue: 0.5), in: RoundedRectangle(cornerRadius: 8)).padding(.top, 10)
                Spacer(minLength: 0)
            }.foregroundStyle(Color(white: 0.12)).padding(.horizontal, 24).padding(.top, 46)
        }
        .frame(width: w.width, height: w.height).background(.white).clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.black.opacity(0.14), lineWidth: 0.5))
        .shadow(color: Color(red: 0.12, green: 0.12, blue: 0.35).opacity(0.22), radius: 17, y: 12)
        .offset(x: w.minX, y: w.minY)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
        .environment(\.colorScheme, .light)
    }
    private func plan(_ a: String, _ b: String) -> some View {
        HStack { Text(a); Spacer(minLength: 6); Text(b).fontWeight(.semibold) }.font(.system(size: 11.5)).lineLimit(1).padding(.bottom, 6)
    }
}

/// 오른쪽 칸의 바탕. 첫 장면에서는 창 전체에 깔린다.
struct StageBack: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        LinearGradient(colors: scheme == .dark ? [Color.rgb(0x2C2947), Color.rgb(0x1D3050)] : [Color.rgb(0xECE9FF), Color.rgb(0xDCEBFF)], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}
