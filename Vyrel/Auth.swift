import SwiftUI

struct LoginView: View {
    @EnvironmentObject var store: Store

    @State private var creating = false
    @State private var fullName = ""
    @State private var username = ""
    @State private var password = ""
    @State private var password2 = ""
    @State private var showPassword = false
    @State private var message = ""
    @State private var attempts = 0
    @State private var lockedUntil: Date? = nil
    @State private var now = Date()
    private let tick = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var lockSeconds: Int {
        guard let l = lockedUntil else { return 0 }
        return max(0, Int(l.timeIntervalSince(now).rounded(.up)))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Spacer().frame(height: 40)
                BrandMark(size: 52)
                Text(creating ? "Create your account" : "Sign in to Vyrel")
                    .font(.system(size: 26, weight: .bold))
                    .padding(.top, 14)
                if creating && store.userCount == 0 {
                    Text("The first account created becomes the admin: it can add songs to the library.")
                        .font(.footnote).foregroundColor(Theme.muted).multilineTextAlignment(.center)
                }

                VStack(spacing: 12) {
                    if creating { field("Full name", text: $fullName, secure: false, words: true) }
                    field("Username", text: $username, secure: false, words: false)
                    field("Password", text: $password, secure: !showPassword, words: false)
                    if creating { field("Repeat password", text: $password2, secure: !showPassword, words: false) }
                    Toggle("Show password", isOn: $showPassword).font(.subheadline).tint(Theme.accent)
                }

                if lockSeconds > 0 {
                    Text("Too many wrong tries. Wait \(lockSeconds) s.").font(.subheadline).foregroundColor(Theme.accent)
                } else if !message.isEmpty {
                    Text(message).font(.subheadline).foregroundColor(Theme.accent).multilineTextAlignment(.center)
                }

                Button(creating ? "Create account" : "Sign in") { go() }
                    .buttonStyle(PillButtonStyle())
                    .disabled(lockSeconds > 0)

                Button(creating ? "I already have an account" : "Create a new account") {
                    creating.toggle()
                    message = ""
                }
                .font(.subheadline.weight(.semibold))
                .foregroundColor(Theme.accent)
                .padding(.top, 4)
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 40)
        }
        .background(Theme.bg.ignoresSafeArea())
        .onReceive(tick) { now = $0 }
        .onAppear { if store.userCount == 0 { creating = true } }
    }

    @ViewBuilder
    private func field(_ title: String, text: Binding<String>, secure: Bool, words: Bool) -> some View {
        let cap: TextInputAutocapitalization = words ? .words : .never
        Group {
            if secure {
                SecureField(title, text: text)
            } else {
                TextField(title, text: text)
                    .textInputAutocapitalization(cap)
                    .autocorrectionDisabled(true)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.raised))
    }

    private func go() {
        message = ""
        if creating {
            if username.trimmed.isEmpty || password.isEmpty { message = "Type a username and a password."; return }
            if password != password2 { message = "The two passwords are not the same."; return }
            let err = store.register(username: username, fullName: fullName, password: password)
            if !err.isEmpty { message = err; return }
            _ = store.signIn(username: username, password: password)
        } else {
            if store.signIn(username: username, password: password) { return }
            attempts += 1
            if attempts >= 3 {
                attempts = 0
                lockedUntil = Date().addingTimeInterval(30)
                now = Date()
                message = ""
            } else {
                message = "Wrong username or password."
            }
        }
    }
}

struct WelcomeView: View {
    @EnvironmentObject var store: Store

    @State private var progress: Double = 0
    @State private var hold: Double = 0
    @State private var done = false
    private let timer = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()
    private let loadSeconds: Double = 8
    private let steps = ["Signing you in", "Loading your library", "Syncing playlists", "Starting the player"]
    private let stepAt: [Double] = [0, 0.25, 0.55, 0.85]

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        if h < 12 { return "Good morning" }
        if h < 18 { return "Good afternoon" }
        return "Good evening"
    }

    private var firstName: String {
        let n = store.currentUser?.fullName.trimmed ?? ""
        if !n.isEmpty { return String(n.split(separator: " ").first ?? Substring(n)) }
        return store.currentUser?.username ?? ""
    }

    private var stepText: String {
        var s = steps[0]
        for i in 0..<steps.count where progress >= stepAt[i] { s = steps[i] }
        return s
    }

    private var lastLoginText: String {
        guard let p = store.previousLogin else { return "This is your first sign-in. Welcome!" }
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return "Last sign-in: " + f.string(from: p)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                BrandMark(size: 30)
                Spacer()
                Text(Date(), style: .date).font(.footnote).foregroundColor(Theme.muted)
            }
            .padding(.top, 20)

            Spacer()

            Text(greeting).font(.title3).foregroundColor(Theme.muted)
            Text(firstName).font(.system(size: 44, weight: .heavy)).lineLimit(1).minimumScaleFactor(0.5)
            Text(lastLoginText).font(.subheadline).foregroundColor(Theme.muted).padding(.top, 4)

            HStack(spacing: 12) {
                tile("\(store.data.tracks.count)", "songs")
                tile("\(store.artists().count)", "artists")
                tile("\(store.playlists.count)", "playlists")
            }
            .padding(.top, 26)

            Spacer()

            HStack(alignment: .center, spacing: 3) {
                ForEach(0..<44, id: \.self) { i in
                    let h = 8 + 34 * abs(sin(Double(i) * 0.55)) * (0.55 + 0.45 * abs(cos(Double(i) * 0.21)))
                    Capsule()
                        .fill(Double(i) / 44.0 < progress ? Theme.accent : Theme.raised)
                        .frame(width: 4, height: h)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 46)

            HStack {
                Text(stepText + "...").font(.subheadline).foregroundColor(Theme.muted)
                Spacer()
                Text("\(Int(progress * 100))%").font(.subheadline.weight(.bold))
            }
            .padding(.top, 8)
            ProgressView(value: progress).tint(Theme.accent).padding(.top, 4)
            Text("Tap anywhere to skip").font(.caption).foregroundColor(Theme.muted).frame(maxWidth: .infinity).padding(.top, 14)
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 24)
        .background(Theme.bg.ignoresSafeArea())
        .contentShape(Rectangle())
        .onTapGesture { finish() }
        .onReceive(timer) { _ in
            if done { return }
            if progress < 1 {
                progress = min(1, progress + 0.05 / loadSeconds)
            } else {
                hold += 0.05
                if hold >= 0.5 { finish() }
            }
        }
    }

    private func finish() {
        if done { return }
        done = true
        store.showWelcome = false
    }

    private func tile(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 26, weight: .bold))
            Text(label).font(.caption).foregroundColor(Theme.muted)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.raised))
    }
}
