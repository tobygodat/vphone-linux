import Foundation
import UIKit

public enum MFMailComposeResult: Int, Sendable { case cancelled, saved, sent, failed }
public enum MessageComposeResult: Int, Sendable { case cancelled, sent, failed }

@MainActor public protocol MFMailComposeViewControllerDelegate: AnyObject {
    func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: (any Error)?)
}
extension MFMailComposeViewControllerDelegate {
    public func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: (any Error)?) {}
}
@MainActor public protocol MFMessageComposeViewControllerDelegate: AnyObject {
    func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult)
}

/// No mail account is set up here, which apps must handle: `canSendMail()` is false. Making one anyway stops the app.
open class MFMailComposeViewController: UINavigationController {
    nonisolated open class func canSendMail() -> Bool { false }
    public weak var mailComposeDelegate: (any MFMailComposeViewControllerDelegate)?
    public init() { fatalError("vphone: mail is not available; check MFMailComposeViewController.canSendMail()") }
    public required init?(coder: NSCoder) { fatalError("vphone: mail is not available; check MFMailComposeViewController.canSendMail()") }
    open func setSubject(_ subject: String) {}
    open func setToRecipients(_ recipients: [String]?) {}
    open func setCcRecipients(_ recipients: [String]?) {}
    open func setBccRecipients(_ recipients: [String]?) {}
    open func setMessageBody(_ body: String, isHTML: Bool) {}
    open func addAttachmentData(_ attachment: Data, mimeType: String, fileName: String) {}
}
open class MFMessageComposeViewController: UINavigationController {
    nonisolated open class func canSendText() -> Bool { false }
    nonisolated open class func canSendAttachments() -> Bool { false }
    nonisolated open class func canSendSubject() -> Bool { false }
    public weak var messageComposeDelegate: (any MFMessageComposeViewControllerDelegate)?
    open var recipients: [String]?
    open var body: String?
    open var subject: String?
    public init() { fatalError("vphone: messages are not available; check MFMessageComposeViewController.canSendText()") }
    public required init?(coder: NSCoder) { fatalError("vphone: messages are not available; check MFMessageComposeViewController.canSendText()") }
}
