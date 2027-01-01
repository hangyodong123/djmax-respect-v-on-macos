import AppKit
import SwiftUI
import DJMAXCore

struct LaunchAppReviewSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var review = LaunchAppReview<NSRunningApplication>(launcherPID: getpid())
    let launch: () -> Void

    private var choosing: Bool { review.phase == .selecting }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(choosing ? "게임을 시작하기 전에 종료할 앱이 있나요?" : "선택한 앱 종료 확인",
                  systemImage: "macwindow.on.rectangle")
                .font(.title3.bold())
            if choosing {
                Text("선택한 앱의 모든 창에 종료를 요청합니다. 진행 중인 작업을 먼저 저장해 주세요.")
                    .foregroundStyle(.secondary)
                HStack {
                    Text("실행 중 \(review.apps.count)개 · 선택 \(review.selected.count)개")
                        .monospacedDigit()
                    Spacer()
                    Button("전체 선택") { review.selectAll(true) }
                        .disabled(review.selected.count == review.apps.count)
                    Button("전체 해제") { review.selectAll(false) }
                        .disabled(review.selected.isEmpty)
                }
                .font(.callout)
            } else {
                HStack {
                    if review.phase == .waiting { ProgressView().controlSize(.small) }
                    Text(review.phase == .waiting
                         ? "종료를 기다리고 있습니다. 각 앱에서 저장 요청을 확인해 주세요."
                         : "아직 열려 있는 앱이 있습니다. 직접 닫고 확인하거나 그대로 진행하세요.")
                        .foregroundStyle(.secondary)
                }
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(review.apps, id: \.self) { app in
                        HStack(spacing: 9) {
                            if choosing {
                                Toggle(isOn: Binding(
                                    get: { review.selected.contains(app) },
                                    set: { review.select(app, $0) }
                                )) {
                                    appLabel(app)
                                }
                                .toggleStyle(.checkbox)
                            } else {
                                appLabel(app)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        Divider()
                    }
                }
            }
            .frame(height: 248)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                if review.apps.isEmpty && choosing {
                    Text("종료할 수 있는 다른 앱이 없습니다.").foregroundStyle(.secondary)
                }
            }

            Text(choosing
                 ? "이번 실행에만 적용됩니다. 앱을 강제로 종료하지 않습니다."
                 : "게임 시작을 취소해도 이미 보낸 종료 요청은 취소되지 않습니다.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Button(choosing ? "취소" : "게임 시작 취소") {
                    review.cancel()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                if choosing {
                    Button("그대로 실행", action: launch)
                    Button("선택 종료 후 실행") { review.requestQuit() }
                        .buttonStyle(.borderedProminent)
                        .disabled(review.selected.isEmpty)
                } else if review.phase == .unresolved {
                    Button("다시 확인") { review.checkPending(stopWaiting: true) }
                    Button("남은 앱을 두고 실행", action: launch)
                        .buttonStyle(.borderedProminent)
                }
            }
            .controlSize(.large)
        }
        .padding(22)
        .frame(width: 530)
        .interactiveDismissDisabled(!choosing)
        .onAppear { review.refresh(NSWorkspace.shared.runningApplications) }
        .onReceive(NSWorkspace.shared.publisher(for: \.runningApplications, options: [.new])
            .receive(on: RunLoop.main)) { _ in
            if choosing { review.refresh(NSWorkspace.shared.runningApplications) }
        }
        .task(id: review.phase) {
            switch review.phase {
            case .waiting:
                // Run only while this sheet is visible. A rejected or delayed
                // quit always requires another explicit decision.
                for tick in 1...40 {
                    do { try await Task.sleep(for: .milliseconds(200)) } catch { return }
                    guard !Task.isCancelled, review.phase == .waiting else { return }
                    review.checkPending(stopWaiting: tick == 40)
                    if review.phase != .waiting { return }
                }
            case .ready:
                if !Task.isCancelled { launch() }
            default: break
            }
        }
    }

    private func appLabel(_ app: NSRunningApplication) -> some View {
        HStack(spacing: 9) {
            if let icon = app.icon {
                Image(nsImage: icon).resizable().frame(width: 26, height: 26)
            }
            Text(app.localizedName ?? "").lineLimit(1)
            Spacer()
            if app.isHidden { Text("숨김").font(.caption).foregroundStyle(.secondary) }
        }
        .contentShape(Rectangle())
        .help(app.bundleURL?.path ?? "")
    }
}
