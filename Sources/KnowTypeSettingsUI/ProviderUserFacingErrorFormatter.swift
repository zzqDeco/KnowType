import Foundation
import KnowTypeProviders
#if canImport(Security)
import Security
#endif

enum ProviderUserFacingErrorFormatter {
    static func message(for error: Error) -> String {
        if let vmError = error as? ProviderProfilesViewModelError {
            return vmError.localizedDescription
        }
        if let draftError = error as? ProviderProfileDraftError {
            switch draftError {
            case .invalidBaseURL:
                return SettingsLocalization.string("settings.provider.error.invalidBaseURL")
            }
        }
        if let providerError = error as? ProviderError {
            switch providerError {
            case .missingAPIKey:
                return SettingsLocalization.string("settings.provider.error.missingAPIKey")
            case .invalidResponse(let detail):
                return settingsFormat("settings.provider.error.invalidResponse", detail)
            case .httpStatus(let status, let body):
                let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty {
                    return settingsFormat("settings.provider.error.httpStatus", Int64(status))
                }
                return settingsFormat("settings.provider.error.httpStatusWithBody", Int64(status), trimmed)
            case .invalidTemplate(let detail):
                return settingsFormat("settings.provider.error.invalidTemplate", detail)
            }
        }
        if let rateLimitError = error as? ProviderRateLimitError {
            if let retryAfter = rateLimitError.retryAfterSeconds,
               retryAfter.isFinite,
               retryAfter >= 0 {
                return settingsFormat(
                    "settings.provider.error.rateLimitedRetryAfter",
                    Int64(rateLimitError.statusCode),
                    Int64(retryAfter.rounded(.up))
                )
            }
            return settingsFormat("settings.provider.error.rateLimited", Int64(rateLimitError.statusCode))
        }
        if let budgetError = error as? ProviderRequestBudgetError {
            return settingsFormat(
                "settings.provider.error.requestBudgetExceeded",
                budgetError.component,
                Int64(budgetError.byteCount),
                Int64(budgetError.limit)
            )
        }
        #if canImport(Security)
        if let keychainError = error as? KeychainError {
            switch keychainError {
            case .osStatus(let status):
                if status == errSecUserCanceled {
                    return settingsFormat("settings.provider.error.keychainCancelled", Int64(status))
                }
                if status == errSecAuthFailed || status == errSecInteractionNotAllowed {
                    return settingsFormat("settings.provider.error.keychainAccessDenied", Int64(status))
                }
                if let detail = SecCopyErrorMessageString(status, nil) as String?,
                   !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    return settingsFormat("settings.provider.error.keychainStatusDetail", Int64(status), detail)
                }
                return settingsFormat("settings.provider.error.keychainStatus", Int64(status))
            case .invalidUTF8Data:
                return SettingsLocalization.string("settings.provider.error.keychainInvalidUTF8")
            }
        }
        #endif
        if let storeError = error as? ProviderProfileStoreError {
            switch storeError {
            case .unsupportedSchemaVersion(let version):
                return settingsFormat("settings.provider.error.unsupportedSchema", Int64(version))
            case .revisionConflict(let expected, let actual):
                return settingsFormat(
                    "settings.provider.error.revisionConflict",
                    Int64(clamping: expected),
                    Int64(clamping: actual)
                )
            case .revisionOverflow:
                return SettingsLocalization.string("settings.provider.error.revisionOverflow")
            case .lockFailed(let path, let code):
                return settingsFormat("settings.provider.error.lockFailed", path, Int64(code))
            case .filePermissionUpdateFailed(let path, let code):
                return settingsFormat("settings.provider.error.filePermissionFailed", path, Int64(code))
            }
        }
        if let urlError = error as? URLError {
            let safeURL = urlError.failureURLString.map {
                ProviderEndpointURLPolicy.privacySafeSummary(rawValue: $0)
            }
            switch urlError.code {
            case .timedOut:
                if let safeURL, !safeURL.isEmpty {
                    return settingsFormat("settings.provider.error.urlTimedOutWithURL", safeURL)
                }
                return SettingsLocalization.string("settings.provider.error.urlTimedOut")
            case .cannotFindHost, .dnsLookupFailed:
                if let safeURL, !safeURL.isEmpty {
                    return settingsFormat("settings.provider.error.urlCannotFindHostWithURL", safeURL)
                }
                return SettingsLocalization.string("settings.provider.error.urlCannotFindHost")
            case .cannotConnectToHost:
                if let safeURL, !safeURL.isEmpty {
                    return settingsFormat("settings.provider.error.urlCannotConnectWithURL", safeURL)
                }
                return SettingsLocalization.string("settings.provider.error.urlCannotConnect")
            case .notConnectedToInternet, .networkConnectionLost:
                return SettingsLocalization.string("settings.provider.error.urlOffline")
            case .secureConnectionFailed,
                 .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot,
                 .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid:
                return settingsFormat("settings.provider.error.urlTLSFailed", Int64(urlError.errorCode))
            default:
                return urlError.localizedDescription
            }
        }
        return error.localizedDescription
    }
}
