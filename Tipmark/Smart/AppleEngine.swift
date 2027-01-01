import FoundationModels
import UIKit

/// Il modello di Apple: gratuito e tutto sull'iPhone.
struct AppleEngine: AIEngine {
    let name = "Apple", isExternal = false
    var problem: @Sendable () -> String? = { AppleEngine.missing() }

    static var seesImages: Bool { SystemLanguageModel.default.capabilities.contains(.vision) }
    static func missing() -> String? {
        switch SystemLanguageModel.default.availability {
        case .available: nil
        case .unavailable(.deviceNotEligible): String(localized: "Questo dispositivo non ha Apple Intelligence.")
        case .unavailable(.appleIntelligenceNotEnabled): String(localized: "Apple Intelligence è spenta. Si accende in Impostazioni › Apple Intelligence e Siri.")
        case .unavailable(.modelNotReady): String(localized: "Il modello di Apple si sta ancora scaricando. Riprova più tardi.")
        default: String(localized: "Il modello di Apple non è disponibile in questo momento.")
        }
    }
    func answer(_ r: AIRequest) async throws -> String {
        guard problem() == nil else { throw AIError.unavailable }
        let s = LanguageModelSession(instructions: r.instructions)
        do {
            let t: String
            if Self.seesImages, let im = r.image.flatMap(UIImage.init(data:))?.cgImage { t = try await s.respond(to: Prompt { r.text; Attachment(im) }).content } else { t = try await s.respond(to: r.text).content }
            guard !t.isEmpty else { throw AIError.badAnswer }
            return t
        } catch let e as LanguageModelError {
            switch e {
            case .contextSizeExceeded: throw AIError.tooLong
            case .rateLimited: throw AIError.rateLimited
            case .guardrailViolation, .refusal: throw AIError.refused
            default: throw AIError.silent
            }
        } catch let e as AIError { throw e } catch is CancellationError { throw CancellationError() } catch { throw AIError.silent }
    }
}
