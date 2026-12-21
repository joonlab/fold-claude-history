import SwiftUI

@main
struct HistoryApp: App {
    @State private var st = AppState()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView(active: phase == .active)
                .environment(st)
                .preferredColorScheme(st.theme == "dark" ? .dark : st.theme == "light" ? .light : nil)
                .onOpenURL { u in
                    // 관제실 대화 머리의 «전체 기록»(D7) — cchistory://session/{sid}
                    guard let sid = linkSid(u) else { return }
                    st.sheet = nil
                    st.sel = sid
                    if st.layout == "one" { st.path = [sid] }
                    if st.index != nil && st.sess(sid) == nil { Task { await st.refresh() } }
                }
        }
        .commands { HistoryCommands(st: st) }
    }
}

struct RootView: View {
    @Environment(AppState.self) private var st
    let active: Bool

    var body: some View {
        LayoutRoot(active: active)
        .background(H.bg)
        .tint(H.accent)
        .overlay(alignment: .bottom) {
            if let (msg, bad) = st.toast {
                Text(msg).font(.system(size: 13, weight: .semibold)).foregroundStyle(H.onAccent)
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .background(bad ? H.danger : H.text, in: Capsule())
                    .padding(.bottom, 84)
                    .transition(.opacity)
            }
        }
        .task {
            st.loadCache()
            // QA 훅 — 실행 인자(-qaOpen <sid> · -qaFind <단어> · -qaQuery <질의> · -qaSheet folders|tags|settings)로 화면을 바로 연다.
            // 실행 인자는 UserDefaults 인자 영역으로만 들어오고 저장되지 않는다
            let ud = UserDefaults.standard
            if let sid = ud.string(forKey: "qaOpen") {
                if let f = ud.string(forKey: "qaFind") { st.conv(sid).changeFind(f) }
                st.sel = sid
                if st.layout == "one" { st.path = [sid] }
            }
            if let s = ud.string(forKey: "qaSheet") { st.sheet = s }
            await st.refresh()
            if let q = ud.string(forKey: "qaQuery") { st.query = q; st.startSearch(q) }
        }
        // 살아 있는 세션 5초마다(화면이 보일 때만)
        .task(id: active) {
            while active && !Task.isCancelled {
                await st.pollLive()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
        // 돌아올 때 30초 넘게 묵었으면 다시 받고, 켜져 있는 동안 2분마다(ETag 라 304 면 싸다)
        .task(id: active) {
            guard active else { return }
            if let ix = st.index, nowMs() - ix.fetchedAt > 30_000 { await st.refresh() }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 120_000_000_000)
                if Task.isCancelled { break }
                await st.refresh()
            }
        }
        .task(id: st.toast?.0) {
            guard st.toast != nil else { return }
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            withAnimation { st.toast = nil }
        }
        .sheet(isPresented: Binding(get: { st.sheet != nil }, set: { if !$0 { st.sheet = nil } })) {
            SheetView().environment(st)
                .preferredColorScheme(st.theme == "dark" ? .dark : st.theme == "light" ? .light : nil)
        }
    }
}
