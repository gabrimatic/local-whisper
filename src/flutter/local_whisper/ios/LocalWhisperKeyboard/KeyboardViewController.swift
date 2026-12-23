// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

import UIKit

/// The keyboard runs without Full Access. Apple then gives it no shared
/// container with the app, no pasteboard and no sound or haptic feedback, so
/// it offers Verify, punctuation and editing keys and reads no app data.
final class KeyboardViewController: UIInputViewController {
  private let verificationToken = "[[LOCAL_WHISPER_KEYBOARD_VERIFIED]]"
  private let accent = UIColor(red: 117 / 255, green: 227 / 255, blue: 190 / 255, alpha: 1.0)
  private let panel = UIColor(red: 22 / 255, green: 26 / 255, blue: 29 / 255, alpha: 1.0)
  private let surface = UIColor(red: 44 / 255, green: 50 / 255, blue: 57 / 255, alpha: 1.0)
  private let raised = UIColor(red: 58 / 255, green: 66 / 255, blue: 74 / 255, alpha: 1.0)

  override func loadView() {
    let keyboardView = UIInputView(frame: .zero, inputViewStyle: .keyboard)
    keyboardView.allowsSelfSizing = true
    view = keyboardView
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = panel
    view.isOpaque = true
    view.clipsToBounds = true
    // The keyboard has a fixed height, so its labels stop growing at the
    // largest standard text size instead of being pushed out of view at the
    // accessibility sizes.
    view.maximumContentSizeCategory = .extraExtraExtraLarge
    buildKeyboard()
  }

  private func buildKeyboard() {
    let root = UIStackView()
    root.axis = .vertical
    root.spacing = 6
    root.translatesAutoresizingMaskIntoConstraints = false
    root.layoutMargins = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
    root.isLayoutMarginsRelativeArrangement = true

    root.addArrangedSubview(actionRow())
    root.addArrangedSubview(buttonRow([
      key(",", spoken: "Comma", text: ", "),
      key(".", spoken: "Period", text: ". "),
      key("?", spoken: "Question mark", text: "? "),
      key("!", spoken: "Exclamation mark", text: "! "),
      key("return", spoken: "Return", text: "\n"),
    ]))
    let bottomButtons = needsInputModeSwitchKey
      ? [
        key("next", spoken: "Next keyboard", action: #selector(advanceKeyboard), style: .utility),
        key("space", spoken: "Space", text: " ", weight: 2.6),
        key("delete", spoken: "Delete", action: #selector(deleteBackward), style: .utility),
      ]
      : [
        key("space", spoken: "Space", text: " ", weight: 2.6),
        key("delete", spoken: "Delete", action: #selector(deleteBackward), style: .utility),
      ]
    root.addArrangedSubview(weightedButtonRow(bottomButtons))

    view.addSubview(root)
    NSLayoutConstraint.activate([
      root.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      root.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      root.topAnchor.constraint(equalTo: view.topAnchor),
      root.bottomAnchor.constraint(equalTo: view.bottomAnchor),
      view.heightAnchor.constraint(equalToConstant: 152),
    ])
  }

  private func actionRow() -> UIStackView {
    let title = UILabel()
    title.text = "Local Whisper"
    title.font = .preferredFont(forTextStyle: .subheadline)
    title.adjustsFontForContentSizeCategory = true
    title.textColor = .white

    let subtitle = UILabel()
    subtitle.text = "Dictate in the app, then paste here"
    subtitle.font = .preferredFont(forTextStyle: .caption2)
    subtitle.adjustsFontForContentSizeCategory = true
    subtitle.textColor = UIColor.white.withAlphaComponent(0.66)
    subtitle.adjustsFontSizeToFitWidth = true
    subtitle.minimumScaleFactor = 0.8

    let labels = UIStackView(arrangedSubviews: [title, subtitle])
    labels.axis = .vertical
    labels.spacing = 2
    labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let verifyButton = key(
      "Verify",
      spoken: "Verify keyboard setup",
      action: #selector(verifySetup),
      style: .accent
    )
    verifyButton.widthAnchor.constraint(equalToConstant: 108).isActive = true

    let row = UIStackView(arrangedSubviews: [labels, verifyButton])
    row.axis = .horizontal
    row.alignment = .center
    row.distribution = .fill
    row.spacing = 12
    return row
  }

  private func buttonRow(_ buttons: [UIButton]) -> UIStackView {
    let row = UIStackView(arrangedSubviews: buttons)
    row.axis = .horizontal
    row.distribution = .fillEqually
    row.spacing = 6
    return row
  }

  private func weightedButtonRow(_ buttons: [UIButton]) -> UIStackView {
    let row = UIStackView(arrangedSubviews: buttons)
    row.axis = .horizontal
    row.distribution = .fillProportionally
    row.spacing = 6
    return row
  }

  private enum KeyStyle {
    case normal
    case utility
    case accent
  }

  private func key(
    _ title: String,
    spoken: String,
    text: String? = nil,
    action: Selector? = nil,
    style: KeyStyle = .normal,
    weight: CGFloat = 1
  ) -> UIButton {
    var configuration = UIButton.Configuration.filled()
    configuration.title = title
    configuration.baseForegroundColor = style == .accent ? .black : .white
    configuration.baseBackgroundColor = switch style {
    case .accent:
      accent
    case .utility:
      raised
    case .normal:
      surface
    }
    configuration.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4)
    configuration.background.cornerRadius = 7
    configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
      var outgoing = incoming
      outgoing.font = .systemFont(
        ofSize: title.count > 7 ? 12 : 14,
        weight: style == .accent ? .bold : .semibold
      )
      return outgoing
    }
    let button = UIButton(configuration: configuration)
    button.titleLabel?.adjustsFontSizeToFitWidth = true
    button.titleLabel?.minimumScaleFactor = 0.75
    button.heightAnchor.constraint(equalToConstant: style == .accent ? 34 : 38).isActive = true
    button.accessibilityLabel = spoken
    if let text {
      button.accessibilityIdentifier = text
      button.addTarget(self, action: #selector(insertButtonText(_:)), for: .touchUpInside)
    } else if let action {
      button.addTarget(self, action: action, for: .touchUpInside)
    }
    button.widthAnchor.constraint(greaterThanOrEqualToConstant: 37 * weight).isActive = true
    return button
  }

  @objc private func insertButtonText(_ sender: UIButton) {
    guard let text = sender.accessibilityIdentifier else { return }
    textDocumentProxy.insertText(text)
  }

  @objc private func deleteBackward() {
    textDocumentProxy.deleteBackward()
  }

  @objc private func advanceKeyboard() {
    advanceToNextInputMode()
  }

  @objc private func verifySetup() {
    textDocumentProxy.insertText(verificationToken)
  }
}
