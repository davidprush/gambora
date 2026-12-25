import dnssd
import Foundation

/// Finds out whether macOS lets this app use the local network.
///
/// A browser and a listener both report that they are ready while macOS is still asking the player for permission,
/// so their states say nothing. An announcement is confirmed only once the network can really be used. This one has a
/// random name and a service type of its own, leads nowhere, and is withdrawn as soon as the answer is known.
@MainActor
final class NetworkProbe {
    static let serviceType = "_gambora-probe._tcp"

    nonisolated(unsafe) private var reference: DNSServiceRef?
    private var answer: ((DNSServiceErrorType?) -> Void)?

    /// Calls back once: with nil when the network can be used, or with the error. While macOS waits for the player nothing happens.
    func ask(_ answer: @escaping (DNSServiceErrorType?) -> Void) {
        cancel()
        self.answer = answer
        let name = "gambora-" + String(UInt32.random(in: .min ... .max), radix: 16)
        let context = Unmanaged.passUnretained(self).toOpaque()
        // Port 9 is the discard port. Nobody is expected to connect.
        let status = DNSServiceRegister(&reference, 0, 0, name, NetworkProbe.serviceType, nil, nil, UInt16(9).bigEndian, 0, nil, { _, _, error, _, _, _, context in
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<NetworkProbe>.fromOpaque(context).takeUnretainedValue().finish(error == kDNSServiceErr_NoError ? nil : error)
            }
        }, context)
        guard status == kDNSServiceErr_NoError, let reference else { return finish(status) }
        DNSServiceSetDispatchQueue(reference, .main)
    }

    private func finish(_ error: DNSServiceErrorType?) {
        let answer = answer
        cancel()
        answer?(error)
    }

    /// The session that owns this object lives and ends on the main queue, where the callbacks arrive too.
    deinit { if let reference { DNSServiceRefDeallocate(reference) } }

    func cancel() {
        answer = nil
        if let reference { DNSServiceRefDeallocate(reference) }
        reference = nil
    }
}
