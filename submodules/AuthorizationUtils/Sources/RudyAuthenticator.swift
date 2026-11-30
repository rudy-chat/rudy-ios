import Foundation
import TelegramPresentationData

/// Rudy Authenticator: Rudy's login codes can arrive through a Telegram bot. The server answers auth.sendCode and
/// auth.resendCode with auth.sentCodeTypeFragmentSms whose url points at the bot in Telegram: https://t.me/RudyAuth_Bot
/// when the number is linked (the code is in the bot chat), https://t.me/RudyAuth_Bot?start=link when it is not linked
/// yet. Any other url is a real Fragment url. A next_type of auth.codeTypeFragmentSms means the bot as well.
///
/// The strings are Rudy's own, not Telegram language pack keys, so a server language pack cannot override them; they
/// are English, or Persian when the app's language is Persian (as the Android app's values-fa).
public enum RudyAuthenticator {
    public static let botUsername = "RudyAuth_Bot"

    /// True when the url is the Rudy Authenticator bot in Telegram (https://t.me/RudyAuth_Bot, any query).
    public static func isBotUrl(_ url: String) -> Bool {
        guard let components = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        guard let scheme = components.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            return false
        }
        guard components.host?.lowercased() == "t.me" else {
            return false
        }
        var path = components.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        return path.lowercased() == "/" + botUsername.lowercased()
    }

    /// True when the url is the bot's "not linked yet" form (https://t.me/RudyAuth_Bot?start=link).
    public static func isActivationUrl(_ url: String) -> Bool {
        guard isBotUrl(url), let components = URLComponents(string: url.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            return false
        }
        return components.queryItems?.contains(where: { $0.name == "start" && $0.value == "link" }) ?? false
    }

    public struct Strings {
        private let persian: Bool

        public init(strings: PresentationStrings) {
            let code = strings.primaryComponent.languageCode.lowercased()
            self.persian = code == "fa" || code.hasPrefix("fa-")
        }

        public var activateTitle: String {
            return self.persian ? "ابتدا دریافت کد رو فعال کن" : "Turn on code delivery first"
        }
        public var activateText: String {
            return self.persian ? "برای دریافت کد ورود، وارد ربات رسمی رودی در تلگرام شو و شماره خودت رو به اشتراک بذار." : "To get your login code, open Rudy's official bot in Telegram and share your number."
        }
        public var activateButton: String {
            return self.persian ? "فعال‌سازی در تلگرام" : "Activate in Telegram"
        }
        public var activatedContinue: String {
            return self.persian ? "فعال کردم، ادامه بده" : "I've activated it, continue"
        }
        public var sentCodeTitle: String {
            return self.persian ? "کد رو در تلگرام ببین" : "Check Telegram"
        }
        /// Markdown: the phone number and the bot's name in bold.
        public func sentCode(_ phoneNumber: String) -> String {
            return self.persian ? "کد ورود برای **\(phoneNumber)** توسط ربات **Rudy Authenticator** در تلگرام ارسال شد." : "We've sent the code for **\(phoneNumber)** to the **Rudy Authenticator** bot in Telegram."
        }
        public var openBot: String {
            return self.persian ? "باز کردن ربات در تلگرام" : "Open the bot in Telegram"
        }
        public var notActivatedYet: String {
            return self.persian ? "هنوز فعال نشده. اول در ربات تلگرام شماره‌ات رو به اشتراک بذار." : "Not activated yet. Share your number with the bot in Telegram first."
        }
        public var didNotGetCode: String {
            return self.persian ? "ارسال کد از طریق ربات Rudy Authenticator در تلگرام" : "Send the code via the Rudy Authenticator bot in Telegram"
        }
    }
}
