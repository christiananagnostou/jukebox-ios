import SwiftUI

#if DEBUG
  #Preview("Sign in — choose a method") {
    NavigationStack {
      SignInMethods(
        server: try! ServerAddress("https://music.invalid/library"), showCode: {}, usePassword: {})
    }
  }
#endif

struct SignInPage<Content: View>: View {
  let title: LocalizedStringKey
  let server: ServerAddress?
  let content: Content

  init(_ title: LocalizedStringKey, server: ServerAddress? = nil, @ViewBuilder content: () -> Content) {
    self.server = server
    self.title = title
    self.content = content()
  }

  @Environment(\.verticalSizeClass) private var height
  @Environment(\.dynamicTypeSize) private var type

  private var introInset: CGFloat {
    if server == nil { return AppSpacing.block }
    return height == .compact || type.isAccessibilitySize ? AppSpacing.block : 72
  }

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: AppSpacing.group) {
        if let server {
          Text(verbatim: server.url.absoluteString).font(AppType.primary.weight(.semibold)).foregroundStyle(AppColor.tint)
            .privacySensitive().accessibilityIdentifier("sign-in-method-server")
        }
        Text(title).font(.largeTitle.weight(.semibold)).tracking(-1).accessibilityAddTraits(.isHeader)
        content.font(AppType.body)
      }
      .padding(.horizontal, server == nil ? AppSpacing.block : 28)
      .padding(.top, introInset)
      .padding(.bottom, AppSpacing.block)
      .frame(maxWidth: AppSize.formWidth, alignment: .leading).frame(maxWidth: .infinity)
    }
    .scrollDismissesKeyboard(.interactively).themeCanvas()
    .navigationTitle(server == nil ? "Jukebox" : "").pageHeader()
    .toolbar {
      if server != nil {
        ToolbarItem(placement: .topBarLeading) {
          SignInBrand().padding(.leading, AppSpacing.detail)
        }.sharedBackgroundVisibility(.hidden)
      }
    }
  }
}

enum SignInControl {
  static let height = AppSize.largeControl
  static let textInset = AppSpacing.edge
}

struct SignInForward: View {
  let title: LocalizedStringKey
  let busy: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Group {
        if busy {
          Image(systemName: AppSymbol.more).font(AppType.section).foregroundStyle(AppColor.onTint)
        } else {
          Image(systemName: "arrow.forward").font(.title3.weight(.semibold))
            .foregroundStyle(AppColor.onTint)
        }
      }
      .frame(width: SignInControl.height, height: SignInControl.height)
      .background(AppColor.tint, in: .circle)
      .contentShape(.rect)
    }
    .buttonStyle(MusicButtonStyle()).accessibilityLabel(Text(title))
  }
}

struct SignInActionRow: View {
  let title: LocalizedStringKey
  var symbol = "chevron.forward"
  let action: () -> Void
  var body: some View {
    Button(action: action) {
      HStack(spacing: AppSpacing.group) {
        Text(title).font(AppType.section).multilineTextAlignment(.leading)
          .frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: symbol).font(.callout.weight(.semibold)).accessibilityHidden(true)
      }
      .frame(minHeight: AppSize.target).contentShape(.rect)
    }
    .buttonStyle(MusicButtonStyle()).foregroundStyle(AppColor.tint)
  }
}

extension View {
  func signInField(focused: Bool, focus: @escaping () -> Void) -> some View {
    signInInput(focus: focus).signInFieldSurface(focused: focused)
  }

  func signInInput(focus: @escaping () -> Void) -> some View {
    textFieldStyle(.plain)
      .padding(.horizontal, SignInControl.textInset).padding(.vertical, AppSpacing.group)
      .frame(maxWidth: .infinity, minHeight: SignInControl.height, alignment: .leading)
      .contentShape(.rect)
      .simultaneousGesture(TapGesture().onEnded { focus() })
  }

  func signInFieldSurface(focused: Bool) -> some View {
    let shape = RoundedRectangle(cornerRadius: AppRadius.panel, style: .continuous)
    return background(AppColor.panel, in: shape)
      .overlay {
        shape.strokeBorder(focused ? AppColor.tint : AppColor.border, lineWidth: focused ? 2 : 1)
          .allowsHitTesting(false).accessibilityHidden(true)
      }
  }

  func signInHelp() -> some View {
    font(.footnote).foregroundStyle(AppColor.supporting)
      .frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct CredentialInput: UIViewRepresentable {
  enum Purpose {
    case username(Binding<String>)
    case password
  }

  final class Fields {
    weak var username: UITextField?
    weak var password: UITextField?
  }

  let purpose: Purpose
  let fields: Fields
  let submit: () -> Void
  @Environment(\.isEnabled) private var enabled

  init(_ purpose: Purpose, fields: Fields, submit: @escaping () -> Void) {
    self.purpose = purpose
    self.fields = fields
    self.submit = submit
  }

  final class Input: UITextField {
    var restingBorder: CGColor?

    override func textRect(forBounds bounds: CGRect) -> CGRect {
      super.textRect(forBounds: bounds.insetBy(dx: SignInControl.textInset, dy: 0))
    }
    override func editingRect(forBounds bounds: CGRect) -> CGRect {
      super.editingRect(forBounds: bounds.insetBy(dx: SignInControl.textInset, dy: 0))
    }
    override func layoutSubviews() {
      super.layoutSubviews()
      layer.borderColor = isFirstResponder ? tintColor.cgColor : restingBorder
      layer.borderWidth = isFirstResponder ? 2 : 1
    }
  }

  final class Coordinator: NSObject, UITextFieldDelegate {
    var input: CredentialInput
    init(_ input: CredentialInput) { self.input = input }
    @objc func changed(_ field: UITextField) {
      if case .username(let binding) = input.purpose { binding.wrappedValue = field.text ?? "" }
    }
    func textFieldDidBeginEditing(_ field: UITextField) { field.setNeedsLayout() }
    func textFieldDidEndEditing(_ field: UITextField) { field.setNeedsLayout() }
    func textFieldShouldReturn(_ field: UITextField) -> Bool {
      switch input.purpose {
      case .username: input.fields.password?.becomeFirstResponder()
      case .password: input.submit()
      }
      return false
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> Input {
    let field = Input()
    field.font = .preferredFont(forTextStyle: .body)
    field.adjustsFontForContentSizeCategory = true
    field.autocorrectionType = .no
    field.autocapitalizationType = .none
    field.spellCheckingType = .no
    field.layer.cornerRadius = 13
    field.layer.cornerCurve = .continuous
    switch purpose {
    case .username(let username):
      fields.username = field
      field.text = username.wrappedValue
      field.textContentType = .username
      field.inlinePredictionType = .no
      field.returnKeyType = .next
      field.placeholder = String(localized: "Username")
      field.accessibilityIdentifier = "sign-in-username"
      field.addTarget(
        context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
    case .password:
      fields.password = field
      field.isSecureTextEntry = true
      field.textContentType = .password
      field.returnKeyType = .go
      field.placeholder = String(localized: "Password")
      field.accessibilityIdentifier = "sign-in-password"
    }
    field.accessibilityLabel = field.placeholder
    field.delegate = context.coordinator
    return field
  }

  func updateUIView(_ field: Input, context: Context) {
    context.coordinator.input = self
    field.isEnabled = enabled
    field.tintColor = UIColor(cgColor: AppColor.tint.resolve(in: context.environment).cgColor)
    field.textColor = UIColor(cgColor: AppColor.onPanel.resolve(in: context.environment).cgColor)
    field.backgroundColor = UIColor(cgColor: AppColor.panel.resolve(in: context.environment).cgColor)
    field.restingBorder = AppColor.border.resolve(in: context.environment).cgColor
    field.setNeedsLayout()
    if case .username(let username) = purpose, !field.isFirstResponder,
      field.text != username.wrappedValue
    {
      field.text = username.wrappedValue
    }
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: Input, context: Context) -> CGSize? {
    CGSize(
      width: proposal.width ?? max(0, uiView.intrinsicContentSize.width),
      height: max(SignInControl.height, ceil(uiView.font?.lineHeight ?? 0) + 2 * AppSpacing.group))
  }
}

struct SignInMethods: View {
  let server: ServerAddress
  let showCode: () -> Void
  let usePassword: () -> Void

  var body: some View {
    SignInPage("Sign in", server: server) {
      Text("Use the same account you use on Jellyfin.").foregroundStyle(AppColor.supporting)
      VStack(spacing: 0) {
        Divider()
        choice("Quick Connect", "Approve on another device.", symbol: "qrcode", action: showCode)
          .accessibilityIdentifier("sign-in-show-code")
        Divider()
        choice("Username and password", "Use your Jellyfin credentials.", symbol: "key", action: usePassword)
          .accessibilityIdentifier("sign-in-password-method")
        Divider()
      }.padding(.top, AppSpacing.roomy)
    }
  }

  private func choice(
    _ title: LocalizedStringKey, _ hint: LocalizedStringKey, symbol: String, action: @escaping () -> Void
  ) -> some View {
    Button(action: action) {
      HStack(spacing: AppSpacing.edge) {
        Image(systemName: symbol).font(.title2).foregroundStyle(AppColor.tint).frame(width: 26)
        VStack(alignment: .leading, spacing: AppSpacing.detail) {
          Text(title).font(AppType.section)
          Text(hint).font(.subheadline).foregroundStyle(AppColor.supporting)
        }.frame(maxWidth: .infinity, alignment: .leading)
        Image(systemName: AppSymbol.forward).font(AppSymbol.disclosure).foregroundStyle(AppColor.supporting)
      }
      .padding(.vertical, AppSpacing.section)
      .multilineTextAlignment(.leading).contentShape(.rect)
    }
    .buttonStyle(.plain).accessibilityLabel(Text(title)).accessibilityHint(Text(hint))
  }
}

struct PasswordSignIn: View {
  let store: PlayerStore
  let server: ServerAddress
  let codesDisabled: Bool
  @Binding var username: String
  private struct Submission {
    let username: String
    let password: String
  }
  @State private var fields = CredentialInput.Fields()
  @State private var submission: Submission?
  private var submitting: Bool { submission != nil }

  var body: some View {
    SignInPage("Sign in with a password", server: server) {
      if codesDisabled {
        Text("This server has sign-in codes turned off.").foregroundStyle(AppColor.supporting)
          .accessibilityIdentifier("sign-in-codes-disabled")
      }
      VStack(alignment: .leading, spacing: AppSpacing.compact) {
        Text("Username").font(AppType.control)
        CredentialInput(.username($username), fields: fields, submit: submit)
          .frame(maxWidth: .infinity)
        Text("Password").font(AppType.control).padding(.top, AppSpacing.detail)
        HStack(spacing: AppSpacing.detail) {
          CredentialInput(.password, fields: fields, submit: submit)
            .frame(maxWidth: .infinity)
          SignInForward(
            title: submitting ? "Signing in…" : "Sign in", busy: submitting, action: submit
          )
          .disabled(submitting || store.busy || username.isEmpty || store.pendingSignOut != nil)
          .accessibilityIdentifier("sign-in-password-submit")
        }
      }.disabled(submitting)
      DisclosureGroup("Need an account or password?") {
        Text(
          "Ask the person who manages this Jellyfin server to create an account for you or help you reset your password."
        )
        .signInHelp()
      }
    }
    .task(id: submitting) {
      guard let submission else { return }
      await store.signIn(
        address: server.url.absoluteString, username: submission.username,
        password: submission.password)
      self.submission = nil
    }
  }

  private func submit() {
    guard !submitting, !store.busy, store.pendingSignOut == nil,
      let usernameField = fields.username, let name = usernameField.text, !name.isEmpty,
      let passwordField = fields.password
    else { return }
    submission = Submission(username: name, password: passwordField.text ?? "")
    passwordField.text = nil
    if usernameField.isFirstResponder { usernameField.resignFirstResponder() }
    if passwordField.isFirstResponder { passwordField.resignFirstResponder() }
  }
}
