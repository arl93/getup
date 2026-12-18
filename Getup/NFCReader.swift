import CoreNFC

/// Reads an NFC tag's unique ID. Any NTAG/MIFARE sticker works; no writing needed.
final class NFCReader: NSObject, NFCTagReaderSessionDelegate {
    private var session: NFCTagReaderSession?
    private var completion: ((String) -> Void)?

    /// NFC is compiled out unless NFC_ENABLED is set (needs a paid developer account + entitlement).
    static var isAvailable: Bool {
        #if NFC_ENABLED
        return NFCTagReaderSession.readingAvailable
        #else
        return false
        #endif
    }

    func begin(prompt: String, completion: @escaping (String) -> Void) {
        guard Self.isAvailable else { return }
        self.completion = completion
        session = NFCTagReaderSession(pollingOption: [.iso14443, .iso15693], delegate: self)
        session?.alertMessage = prompt
        session?.begin()
    }

    func tagReaderSessionDidBecomeActive(_ session: NFCTagReaderSession) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didInvalidateWithError error: Error) {}

    func tagReaderSession(_ session: NFCTagReaderSession, didDetect tags: [NFCTag]) {
        guard let tag = tags.first else { return }
        session.connect(to: tag) { [weak self] error in
            if error != nil {
                session.invalidate(errorMessage: "Couldn't read the tag. Try again.")
                return
            }
            let id: Data?
            switch tag {
            case .miFare(let t): id = t.identifier
            case .iso7816(let t): id = t.identifier
            case .iso15693(let t): id = t.identifier
            case .feliCa(let t): id = t.currentIDm
            @unknown default: id = nil
            }
            guard let id else {
                session.invalidate(errorMessage: "Unsupported tag.")
                return
            }
            session.invalidate()
            let hex = id.map { String(format: "%02x", $0) }.joined()
            DispatchQueue.main.async { self?.completion?("nfc:" + hex) }
        }
    }
}
