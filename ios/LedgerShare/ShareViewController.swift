import UIKit
import UniformTypeIdentifiers

final class ShareViewController: UIViewController {
    private let titleLabel = UILabel()
    private let detail = UILabel()
    private let progress = UIProgressView(progressViewStyle: .default)
    private let done = UIButton(type: .system)

    override func viewDidLoad() {
        super.viewDidLoad()
        preferredContentSize = CGSize(width: 360, height: 270)
        view.backgroundColor = .systemGroupedBackground
        titleLabel.font = .preferredFont(forTextStyle: .headline)
        detail.font = .preferredFont(forTextStyle: .subheadline)
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 0
        for label in [titleLabel, detail] { label.adjustsFontForContentSizeCategory = true }
        titleLabel.text = "Saving to Monthly Ledger"
        done.configuration = .filled()
        done.tintColor = UIColor(red: 0.08, green: 0.38, blue: 0.29, alpha: 1)
        done.setTitle("Done", for: .normal)
        done.isHidden = true
        done.addTarget(self, action: #selector(finish), for: .touchUpInside)
        let stack = UIStackView(arrangedSubviews: [titleLabel, progress, detail, done])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor, constant: -10)
        ])
        Task { await enqueueAttachments() }
    }

    private func enqueueAttachments() async {
        let attachments = (extensionContext?.inputItems as? [NSExtensionItem] ?? []).flatMap { $0.attachments ?? [] }
        var count = 0
        var failures: [String] = []
        do {
            let inbox = try StatementInbox.shared()
            for (index, provider) in attachments.enumerated() {
                detail.text = "Copying PDF \(index + 1) of \(attachments.count)…"
                let suppliedName = provider.suggestedName
                let suggested = suppliedName ?? "PDF \(index + 1)"
                do {
                    try await withCheckedThrowingContinuation { (completion: CheckedContinuation<Void, Error>) in
                        provider.loadFileRepresentation(forTypeIdentifier: UTType.pdf.identifier) { url, _ in
                            guard let url else { completion.resume(throwing: StatementInbox.Failure.invalid); return }
                            do {
                                _ = try inbox.enqueue(url, name: suppliedName)
                                completion.resume()
                            } catch { completion.resume(throwing: error) }
                        }
                    }
                    count += 1
                } catch {
                    let reason = (error as? StatementInbox.Failure)?.localizedDescription ?? "Could not copy PDF."
                    failures.append("\(suggested) · \(reason)")
                }
                progress.progress = Float(index + 1) / Float(attachments.count)
            }
        } catch { failures.append(StatementInbox.Failure.unavailable.localizedDescription) }
        titleLabel.text = "\(count) of \(attachments.count) PDFs queued"
        detail.text = ([count > 0 ? "Open Monthly Ledger to reconcile the queued statements." : "Select downloaded PDFs and try again."]
            + failures.prefix(2) + (failures.count > 2 ? ["\(failures.count - 2) more files failed."] : [])).joined(separator: "\n")
        done.isHidden = false
    }

    @objc private func finish() {
        extensionContext?.completeRequest(returningItems: nil)
    }
}
