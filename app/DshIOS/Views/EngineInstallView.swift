import SwiftUI

/// 本机引擎第一次启动：引擎不随 App 打包（完整包太大，侧载签不过），
/// 这里把它下载到沙盒里再解压。
struct EngineInstallView: View {
    let progress: Double
    let failure: String?
    let retry: () -> Void
    let switchToRemote: () -> Void

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: failure == nil ? "arrow.down.circle" : "exclamationmark.triangle")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(failure == nil ? Palette.ink : Palette.secondary)

            if let failure {
                Text("引擎没有装好")
                    .font(.headline).foregroundStyle(Palette.ink)
                Text(failure)
                    .font(.footnote).foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
                VStack(spacing: 10) {
                    Button(action: retry) {
                        Text("重试").fontWeight(.semibold)
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Palette.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(Palette.onInk)
                    }
                    Button(action: switchToRemote) {
                        Text("改用远程服务器")
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Palette.control, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundStyle(Palette.ink)
                    }
                }
                .padding(.horizontal, 32)
                .padding(.top, 4)
            } else {
                Text("正在准备本机引擎")
                    .font(.headline).foregroundStyle(Palette.ink)
                Text("第一次启动要把引擎下载到这台手机上，约 95 MB。之后不用再下。")
                    .font(.footnote).foregroundStyle(Palette.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)

                if progress < 0.9 {
                    ProgressView().controlSize(.large)
                    Text("正在下载…")
                        .font(.caption).foregroundStyle(Palette.secondary)
                } else {
                    ProgressView(value: min(max((progress - 0.9) / 0.1, 0), 1))
                        .progressViewStyle(.linear)
                        .padding(.horizontal, 48)
                    Text("正在解压…")
                        .font(.caption).foregroundStyle(Palette.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}