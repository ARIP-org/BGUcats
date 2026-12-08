import AuthenticationServices
import SwiftUI

/// Why the sign-in sheet is up over the camera (Home.swift): what the
/// member was about to do, said in its title. The camera opens for anyone;
/// sign-in is asked for only when something needs the account.
enum SignInAsk: String, Identifiable {
    /// "Ready", or a tap on the live card: the cat met is counted to an
    /// account, so the sign-in comes first.
    case collect
    /// Photos sent with no cat said.
    case send
    /// The rest of the app: the feed, Help needed, Social, Profile.
    case app
    /// The collection.
    case collection
    /// The last sign-in ended, was refused, or the member signed out: the
    /// session's note says which.
    case again

    var id: String { rawValue }

    var title: String {
        switch self {
        case .collect: "Sign in to collect this cat"
        case .send: "Sign in to send these photos"
        case .app: "Sign in to see the campus"
        case .collection: "Sign in to see your collection"
        case .again: "BGU Cats"
        }
    }
}

/// Nobody is signed in: a sheet over the camera, with one button, Google,
/// through iOS's own sign-in sheet. Why it is up is its title; why the
/// last sign-in ended, the session's note, under it. "App info" is here
/// too, because a sign-in that fails is exactly when someone is asked to
/// copy it.
struct SignInView: View {
    let world: World
    @ObservedObject var session: Session
    let ask: SignInAsk
    @Environment(\.webAuthenticationSession) private var webAuthenticationSession

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "cat.fill")
                        .font(.system(size: 56))
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                        .padding(.top, 8)
                    Text(ask.title)
                        .font(.title.bold())
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("sign-in.title")
                    Text("Meet the campus cats, name them, and see who others met.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    if let note = session.note {
                        Text(note)
                            .font(.callout)
                            .multilineTextAlignment(.center)
                            .padding()
                            .frame(maxWidth: .infinity)
                            .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 14))
                            .accessibilityIdentifier("sign-in.note")
                    }
                    Button {
                        Task {
                            await session.signIn { url in
                                try await webAuthenticationSession.authenticate(using: url, callbackURLScheme: Site.scheme)
                            }
                        }
                    } label: {
                        Text(session.busy ? "Signing in…" : "Sign in with Google")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .disabled(session.busy)
                    .accessibilityIdentifier("sign-in.google")

                    NavigationLink("App info") {
                        AppInfoView(world: world)
                    }
                    .font(.footnote)
                }
                .padding(24)
            }
        }
    }
}
