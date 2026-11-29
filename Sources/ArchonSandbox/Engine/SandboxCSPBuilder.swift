import Foundation

/// Generates strict Content Security Policy (CSP) directives tailored to the sandbox runtime isolation model.
///
/// WASM-in-WebKit note: `'wasm-unsafe-eval'` is emitted only while
/// `SandboxConfiguration.enableWebAssembly` is true, and `loadWasmModule`
/// additionally refuses to run when the flag is off. Disabling the flag
/// strips the token from the generated policy.
public enum SandboxCSPBuilder: Sendable {
    
    /// Builds the standard CSP directive header based on configuration.
    public static func buildPolicy(configuration: SandboxConfiguration) -> String {
        if let custom = configuration.customCSP {
            return custom
        }
        
        var connectSrc = "'self' sandbox: data: blob:"
        var imgSrc = "'self' sandbox: data: blob:"
        if configuration.allows(.network) {
            let schemes = configuration.effectiveAllowedSchemes
            for scheme in ["http", "https"] where schemes.contains(scheme) {
                connectSrc += " \(scheme):"
                imgSrc += " \(scheme):"
            }
            for scheme in ["ws", "wss"] where schemes.contains(scheme) {
                connectSrc += " \(scheme):"
            }
        }
        
        var scriptSrc = "'self' sandbox: 'unsafe-inline' 'unsafe-eval' blob:"
        if configuration.enableWebAssembly {
            scriptSrc += " 'wasm-unsafe-eval'"
        }
        
        let directives = [
            "default-src 'self' sandbox: data: blob: 'unsafe-inline' 'unsafe-eval'",
            "script-src \(scriptSrc)",
            "style-src 'self' sandbox: data: blob: 'unsafe-inline'",
            "img-src \(imgSrc)",
            "connect-src \(connectSrc)",
            "font-src 'self' sandbox: data: blob:",
            "media-src 'self' sandbox: data: blob:",
            "object-src 'none'",
            "frame-src 'none'",
            "base-uri 'self' sandbox:",
            "form-action 'none'"
        ]
        
        return directives.joined(separator: "; ")
    }
    
    /// Injects one enforced CSP tag at the very start of the document (after a
    /// leading doctype, if any). Existing page-authored CSP
    /// tags are removed because a weaker tag must not disable the host policy.
    public static func injectCSP(into html: String, configuration: SandboxConfiguration) -> String {
        let policy = buildPolicy(configuration: configuration)
        let escapedPolicy = policy
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "\"", with: "&quot;")
        let metaTag = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(escapedPolicy)\">"
        let cspPattern = #"<meta\b[^>]*http-equiv\s*=\s*[\"']?content-security-policy[\"']?[^>]*>"#
        let withoutPagePolicy = html.replacingOccurrences(of: cspPattern, with: "", options: [.regularExpression, .caseInsensitive])
        
        // The tag must precede every byte of page content. Anchoring on a
        // "<head>"/"<html>" literal is unsafe: a page can park that literal in a
        // comment or script string after its own scripts and escape the policy.
        // Only a leading doctype is kept in front so standards mode survives.
        var insertionIndex = withoutPagePolicy.startIndex
        let leading = withoutPagePolicy.prefix(while: { $0.isWhitespace || $0 == "\u{FEFF}" })
        let afterLeading = withoutPagePolicy[leading.endIndex...]
        if afterLeading.lowercased().hasPrefix("<!doctype"),
           let doctypeEnd = afterLeading.firstIndex(of: ">") {
            insertionIndex = withoutPagePolicy.index(after: doctypeEnd)
        }
        var mutated = withoutPagePolicy
        let separator = insertionIndex == withoutPagePolicy.startIndex ? "" : "\n"
        mutated.insert(contentsOf: "\(separator)<head>\n    \(metaTag)\n</head>\n", at: insertionIndex)
        return mutated
    }
}
