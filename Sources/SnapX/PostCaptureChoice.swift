import SwiftUI

/// Both entry points share this gate. A pending choice never reaches the coordinator or defaults.
@MainActor
struct PostCaptureChoice {
    let mode: Binding<PostCaptureLandingMode>
    let confirmation: Binding<Bool>

    var selection: Binding<PostCaptureLandingMode> {
        Binding(get: { mode.wrappedValue }, set: { requested in
            guard requested != mode.wrappedValue else { return }
            if requested == .quickAccessCard {
                confirmation.wrappedValue = true
            } else {
                mode.wrappedValue = requested
            }
        })
    }

    func confirm() {
        mode.wrappedValue = .quickAccessCard
    }
}

struct PostCapturePicker<Content: View>: View {
    @Binding var mode: PostCaptureLandingMode
    @ViewBuilder let content: (Binding<PostCaptureLandingMode>) -> Content
    @State private var isConfirming = false

    var body: some View {
        let choice = PostCaptureChoice(mode: $mode, confirmation: $isConfirming)
        content(choice.selection)
            .alert("开启松手即复制？", isPresented: $isConfirming) {
                Button("取消", role: .cancel) {}
                Button("开启", action: choice.confirm)
            } message: {
                Text("松手后，原图会先写入剪贴板并加入截图历史。需要遮盖敏感内容时，请保留原地标注。")
            }
    }
}
