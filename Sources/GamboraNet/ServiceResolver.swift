import dnssd
import Foundation
import Network

/// Turns a Bonjour service into a host and port. TLS with a pre-shared key connects reliably to a resolved
/// address, while the same connection to a service endpoint can stay in its preparing state on recent macOS.
@MainActor
final class ServiceResolver {
    nonisolated(unsafe) private var reference: DNSServiceRef?
    private var completion: ((NWEndpoint) -> Void)?

    /// Calls back once on the main queue, or never when the service has gone.
    func resolve(_ endpoint: NWEndpoint, completion: @escaping (NWEndpoint) -> Void) {
        cancel()
        guard case .service(let name, let type, let domain, _) = endpoint else {
            completion(endpoint)
            return
        }
        self.completion = completion
        let context = Unmanaged.passUnretained(self).toOpaque()
        let status = DNSServiceResolve(&reference, 0, 0, name, type, domain, { _, _, _, error, _, host, port, _, _, context in
            guard error == kDNSServiceErr_NoError, let host, let context,
                  let port = NWEndpoint.Port(rawValue: UInt16(bigEndian: port)) else { return }
            let target = NWEndpoint.hostPort(host: NWEndpoint.Host(String(cString: host)), port: port)
            MainActor.assumeIsolated {
                let resolver = Unmanaged<ServiceResolver>.fromOpaque(context).takeUnretainedValue()
                let finish = resolver.completion
                resolver.cancel()
                finish?(target)
            }
        }, context)
        guard status == kDNSServiceErr_NoError, let reference else { return cancel() }
        DNSServiceSetDispatchQueue(reference, .main)
    }

    /// The session that owns this object lives and ends on the main queue, where the callbacks arrive too.
    deinit { if let reference { DNSServiceRefDeallocate(reference) } }

    func cancel() {
        completion = nil
        if let reference { DNSServiceRefDeallocate(reference) }
        reference = nil
    }
}
