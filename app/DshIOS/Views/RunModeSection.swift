import SwiftUI

/// 设置里的「运行方式」：引擎跑在手机里，还是连一台服务器。
///
/// Node 在一个进程里只能启动一次，所以切换模式必须重新打开 App：这里只负责把选择
/// 记下来，并告诉用户要重开。
struct RunModeSection: View {
    @ObservedObject private var remote = RemoteDSH.shared
    @EnvironmentObject private var engine: NodeEngine
    @State private var needsRestart = false
    @State private var editingServer = false

    var body: some View {
        Section {
            ForEach(RunMode.allCases) { mode in
                Button {
                    Haptics.select()
                    guard remote.mode != mode else { return }
                    remote.setMode(mode)
                    needsRestart = true
                } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: remote.mode == mode ? "largecircle.fill.circle" : "circle")
                            .foregroundStyle(remote.mode == mode ? Palette.ink : Palette.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mode.title).foregroundStyle(Palette.ink)
                            Text(mode.detail).font(.caption).foregroundStyle(Palette.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .buttonStyle(.plain)
            }

            if remote.mode == .remote {
                Button {
                    editingServer = true
                } label: {
                    LabeledContent {
                        Text(remote.server?.absoluteString ?? String(localized: "未填写"))
                            .lineLimit(1)
                            .foregroundStyle(Palette.secondary)
                    } label: {
                        Label("服务器", systemImage: "network")
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("运行方式")
        } footer: {
            if remote.mode == .remote {
                Text("连服务器时不启动手机里的引擎：对话、文件都在那台机器上，本机能力（日历、健康、照片等）用不了。")
            } else {
                Text("引擎跑在手机里：能用日历、健康、照片和 Mini Apps，但会话和记忆都在本机，和服务器那套互不相通。")
            }
        }
        .alert("重新打开 App 后生效", isPresented: $needsRestart) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text("引擎只能启动一次，切换运行方式需要关掉 App 再打开。")
        }
        .sheet(isPresented: $editingServer) {
            // 已经连上过，重填只是换服务器；连接成功后会重启到新地址。
            RemoteConnectView()
        }
    }
}